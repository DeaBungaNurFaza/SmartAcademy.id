-- Smart Academy LMS - aman dijalankan ulang (tidak menghapus data)
create extension if not exists pgcrypto with schema extensions;
create schema if not exists lms_private;
revoke all on schema lms_private from public, anon, authenticated;
create table if not exists lms_private.users(id text primary key, username text unique, email text, name text, wa text, role text default 'learner', pw text);
create table if not exists lms_private.sessions(token uuid primary key default gen_random_uuid(), user_id text, created timestamptz default now());
create table if not exists lms_private.records(kind text, id text, data jsonb, owner text, primary key(kind,id));
create table if not exists lms_private.attempts(uname text, at timestamptz default now());

-- akun demo (ganti sandinya setelah login!)
insert into lms_private.users(id,username,name,role,pw)
select 'u_'||lower(a),a,b,c,extensions.crypt(encode(extensions.digest(d,'sha256'),'hex'),extensions.gen_salt('bf'))
from (values('Lrn','Peserta Demo','learner','Learner123'),('Trn','Dea Bunga Nur Faza','trainer','Trainer123'),('Enp','Enterprise Coach','coach','Enterprise123'),('Adm','Administrator','admin','Admin123'),('Exe','Executive','executive','Executive123')) v(a,b,c,d)
on conflict do nothing;

create or replace function lms_private.who(t uuid) returns lms_private.users language sql stable security definer set search_path=lms_private,extensions,public as $$
  select u.* from lms_private.users u join lms_private.sessions s on s.user_id=u.id where s.token=t and s.created>now()-interval '30 days' $$;
create or replace function lms_private.has_access(uid text,pid text) returns boolean language sql stable security definer set search_path=lms_private,extensions,public as $$
  select exists(select 1 from lms_private.records p where p.kind='programs' and p.id=pid and (p.data->>'price')::numeric=0)
      or exists(select 1 from lms_private.records e where e.kind='enrollments' and e.owner=uid and e.data->>'programId'=pid and e.data->>'status'='active') $$;

create or replace function public.lms_login(p_user text,p_pw text) returns jsonb language plpgsql security definer set search_path=lms_private,extensions,public as $$
declare u lms_private.users; t uuid;
begin
  if (select count(*) from lms_private.attempts where uname=lower(p_user) and at>now()-interval '15 minutes')>=8 then
    return jsonb_build_object('error','Terlalu banyak percobaan. Coba lagi 15 menit lagi.'); end if;
  select * into u from lms_private.users where lower(username)=lower(p_user) or lower(email)=lower(p_user);
  if u.id is null or u.pw<>crypt(p_pw,u.pw) then
    insert into lms_private.attempts(uname) values(lower(p_user));
    return jsonb_build_object('error','Username/email atau sandi salah.'); end if;
  insert into lms_private.sessions(user_id) values(u.id) returning token into t;
  return jsonb_build_object('token',t,'user',jsonb_build_object('id',u.id,'username',u.username,'role',u.role,'name',u.name));
end $$;

create or replace function public.lms_register(p_username text,p_email text,p_name text,p_pw text,p_wa text) returns jsonb language plpgsql security definer set search_path=lms_private,extensions,public as $$
declare i text:='u'||substr(md5(random()::text),1,8); t uuid;
begin
  if length(coalesce(p_username,''))<3 or length(coalesce(p_pw,''))<20 then return jsonb_build_object('error','Data tidak valid.'); end if;
  if exists(select 1 from lms_private.users where lower(username)=lower(p_username) or (p_email<>'' and lower(email)=lower(p_email))) then
    return jsonb_build_object('error','Username atau email sudah dipakai.'); end if;
  insert into lms_private.users(id,username,email,name,wa,role,pw) values(i,p_username,p_email,p_name,p_wa,'learner',crypt(p_pw,gen_salt('bf')));
  insert into lms_private.sessions(user_id) values(i) returning token into t;
  return jsonb_build_object('token',t,'user',jsonb_build_object('id',i,'username',p_username,'role','learner','name',p_name));
end $$;

create or replace function public.lms_pull(p_token uuid default null) returns jsonb language plpgsql security definer set search_path=lms_private,extensions,public as $$
declare u lms_private.users; wide boolean; r jsonb;
begin
  u:=lms_private.who(p_token); wide:=coalesce(u.role in ('admin','coach','executive'),false);
  r:=jsonb_build_object(
   'programs',coalesce((select jsonb_agg(data) from lms_private.records where kind='programs'),'[]'),
   'settings',coalesce((select jsonb_agg(data) from lms_private.records where kind='settings'),'[]'),
   'materials',coalesce((select jsonb_agg(case when coalesce(u.role in ('admin','trainer','coach'),false) or (u.id is not null and lms_private.has_access(u.id,m.data->>'programId')) then m.data else m.data-array['content','url','questions'] end) from lms_private.records m where m.kind='materials'),'[]'),
   'enrollments',coalesce((select jsonb_agg(data) from lms_private.records where kind='enrollments' and (wide or owner=u.id)),'[]'),
   'progress',coalesce((select jsonb_agg(data) from lms_private.records where kind='progress' and (wide or owner=u.id)),'[]'),
   'certs',coalesce((select jsonb_agg(data) from lms_private.records where kind='certs' and (wide or owner=u.id)),'[]'),
   'users',case when u.role='admin' then coalesce((select jsonb_agg(jsonb_build_object('id',id,'username',username,'email',email,'name',name,'role',role)) from lms_private.users),'[]') else '[]'::jsonb end);
  return r;
end $$;

create or replace function public.lms_put(p_token uuid,p_kind text,p_id text,p_data jsonb) returns void language plpgsql security definer set search_path=lms_private,extensions,public as $$
declare u lms_private.users; d jsonb; ex jsonb; pr jsonb; tot int; got int;
begin
  u:=lms_private.who(p_token);
  if u.id is null then raise exception 'Sesi tidak valid, silakan masuk lagi.'; end if;
  if not (p_kind=any(array['programs','materials','enrollments','progress','certs','settings'])) then raise exception 'Jenis data tidak dikenal.'; end if;
  d:=p_data||jsonb_build_object('id',p_id);
  select data into ex from lms_private.records where kind=p_kind and id=p_id;
  if u.role='admin' then null;
  elsif u.role='trainer' and p_kind='materials' then null;
  elsif u.role='coach' and p_kind='enrollments' and ex is not null then d:=ex||jsonb_build_object('status',d->>'status');
  elsif u.role='learner' and p_kind in ('enrollments','progress','certs') then
    d:=d||jsonb_build_object('userId',u.id);
    if p_kind='enrollments' then
      select data into pr from lms_private.records where kind='programs' and id=d->>'programId';
      if pr is null or p_id<>u.id||'_'||(d->>'programId') then raise exception 'Tidak diizinkan.'; end if;
      if ex is not null then d:=d||jsonb_build_object('status',ex->>'status');
      else
        if pr->>'status'='soon' then raise exception 'Pendaftaran belum dibuka.'; end if;
        d:=d||jsonb_build_object('status',case when (pr->>'price')::numeric=0 or (pr->>'autoVerify')='true' then 'active' else 'pending' end);
      end if;
    elsif p_kind='progress' then
      if p_id<>u.id||'_'||(d->>'programId') or not lms_private.has_access(u.id,d->>'programId') then raise exception 'Tidak diizinkan.'; end if;
      select count(*) into tot from lms_private.records where kind='materials' and data->>'programId'=d->>'programId';
      select count(*) into got from lms_private.records m where kind='materials' and data->>'programId'=d->>'programId' and (d->'done') ? m.id;
      d:=d||jsonb_build_object('complete',tot>0 and got=tot);
    else
      if ex is not null or p_id not like 'SA-%' or not exists(select 1 from lms_private.records where kind='progress' and owner=u.id and data->>'programId'=d->>'programId' and data->>'complete'='true') then raise exception 'Tidak diizinkan.'; end if;
      d:=d||jsonb_build_object('name',u.name);
    end if;
  else raise exception 'Tidak diizinkan.';
  end if;
  insert into lms_private.records(kind,id,data,owner) values(p_kind,p_id,d,d->>'userId')
  on conflict(kind,id) do update set data=excluded.data, owner=excluded.owner;
end $$;

create or replace function public.lms_del(p_token uuid,p_kind text,p_id text) returns void language plpgsql security definer set search_path=lms_private,extensions,public as $$
begin
  if coalesce((lms_private.who(p_token)).role,'')<>'admin' then raise exception 'Hanya admin.'; end if;
  delete from lms_private.records where kind=p_kind and id=p_id;
end $$;
create or replace function public.lms_set_role(p_token uuid,p_id text,p_role text) returns void language plpgsql security definer set search_path=lms_private,extensions,public as $$
begin
  if coalesce((lms_private.who(p_token)).role,'')<>'admin' or p_role not in ('learner','trainer','coach','admin','executive') then raise exception 'Tidak diizinkan.'; end if;
  update lms_private.users set role=p_role where id=p_id;
end $$;
create or replace function public.lms_verify(p_code text) returns jsonb language sql stable security definer set search_path=lms_private,extensions,public as $$
  select data from lms_private.records where kind='certs' and id=upper(p_code) $$;
