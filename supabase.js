// Lapisan Supabase: login, sinkron konten/progres, upload. Aktif jika js/config.js terisi.
/* ===== Supabase (aktif jika config.js terisi; jika kosong aplikasi berjalan mode demo lokal) ===== */
const CFG=window.SA_CONFIG||{},SB=(CFG.SUPABASE_URL&&CFG.SUPABASE_ANON_KEY&&window.supabase)?window.supabase.createClient(CFG.SUPABASE_URL,CFG.SUPABASE_ANON_KEY):null;
if(CFG.SUPABASE_URL&&!window.supabase)setTimeout(()=>toast('Pustaka Supabase gagal dimuat. Cek koneksi internet.'),800);
const COLS=['courses','materials','lit','quizzes','testi','team'],jstr=JSON.stringify;
let SNAP={c:{},u:{},d:[],s:{}},syncT=null;
const prof=r=>({id:r.id,u:r.username||'',name:r.name||'',role:r.role||'peserta',av:r.av||''});
const cKeys=()=>{const o={};COLS.forEach(c=>(db[c]||[]).forEach((it,i)=>o[c+'/'+it.id]={collection:c,id:it.id,pos:i,data:it,_k:i+'|'+jstr(it)}));o['site/main']={collection:'site',id:'main',pos:0,data:db.site,_k:'0|'+jstr(db.site)};return o};
function takeSnap(){SNAP.c={};Object.entries(cKeys()).forEach(([k,r])=>SNAP.c[k]=r._k);SNAP.u={};db.users.filter(u=>!u._lb).forEach(u=>SNAP.u[u.id]=jstr([u.name,u.av,u.role]));SNAP.d=[...(db.done[me?.id]||[])];SNAP.s={...(db.scores[me?.id]||{})}}
async function afterAuth(uid){
 const{data:p,error}=await SB.from('profiles').select('*').eq('id',uid).single();if(error||!p)throw (error||new Error('Profil tidak ditemukan'));
 me=prof(p);db.users=[me];
 if(me.role==='admin'){const{data:all}=await SB.from('profiles').select('*').order('created_at');if(all)db.users=all.map(r=>r.id===me.id?me:prof(r))}
 const[{data:pg},{data:sc},{data:lb}]=await Promise.all([SB.from('progress').select('material_id').eq('user_id',uid),SB.from('scores').select('quiz_id,score').eq('user_id',uid),SB.rpc('leaderboard')]);
 db.done[uid]=(pg||[]).map(r=>r.material_id);db.scores[uid]={};(sc||[]).forEach(r=>db.scores[uid][r.quiz_id]=r.score);
 (lb||[]).forEach(r=>{if(r.id===uid)return;db.scores[r.id]={t:+r.pts};if(!db.users.some(u=>u.id===r.id))db.users.push({id:r.id,u:'',name:r.name,role:'peserta',av:r.av||'',_lb:1})});
 takeSnap();if(!SNAP.hasSite)SNAP.c={};if(me.role==='admin'&&!SNAP.hasSite)queueSync();
}
async function initRemote(){
 E.users.f=E.users.f.filter(f=>['name','role','av'].includes(f[0]));
 try{
  db.users=[];db.done={};db.scores={};
  const{data:rows,error}=await SB.from('content').select('collection,id,pos,data').order('pos');if(error)throw error;
  const st=rows.find(r=>r.collection==='site');SNAP.hasSite=!!st;
  if(st){db.site={...PGD,...seed().site,...st.data};COLS.forEach(c=>{db[c]=rows.filter(r=>r.collection===c).map(r=>r.data)})}
  const{data:{session}}=await SB.auth.getSession();
  if(session)await afterAuth(session.user.id);else takeSnap();
 }catch(e){toast('Gagal terhubung ke Supabase: '+(e.message||e))}
 SB.auth.onAuthStateChange(ev=>{if(ev==='PASSWORD_RECOVERY')setTimeout(async()=>{const np=prompt('Masukkan kata sandi baru (minimal 6 karakter):');if(np){const{error}=await SB.auth.updateUser({password:np});toast(error?error.message:'Kata sandi diperbarui')}},0)});
}
function queueSync(){clearTimeout(syncT);syncT=setTimeout(syncRemote,500)}
async function syncRemote(){
 if(!SB||!me)return;
 try{
  const ops=[],d=db.done[me.id]||[],nd=d.filter(x=>!SNAP.d.includes(x)),rm=SNAP.d.filter(x=>!d.includes(x));
  if(nd.length)ops.push(SB.from('progress').upsert(nd.map(m=>({user_id:me.id,material_id:m})),{onConflict:'user_id,material_id'}));
  if(rm.length)ops.push(SB.from('progress').delete().eq('user_id',me.id).in('material_id',rm));
  const S=db.scores[me.id]||{},ns=Object.entries(S).filter(([q,v])=>SNAP.s[q]!==v);
  if(ns.length)ops.push(SB.from('scores').upsert(ns.map(([q,v])=>({user_id:me.id,quiz_id:q,score:v})),{onConflict:'user_id,quiz_id'}));
  db.users.filter(u=>!u._lb&&(me.role==='admin'||u.id===me.id)).forEach(u=>{if(SNAP.u[u.id]!==jstr([u.name,u.av,u.role]))ops.push(SB.from('profiles').update({name:u.name,av:u.av,role:u.role}).eq('id',u.id))});
  let cnow=null;
  if(me.role==='admin'){cnow=cKeys();const up=Object.values(cnow).filter(r=>SNAP.c[r.collection+'/'+r.id]!==r._k).map(({_k,...r})=>r);
   if(up.length)ops.push(SB.from('content').upsert(up,{onConflict:'collection,id'}));
   Object.keys(SNAP.c).filter(k=>!cnow[k]).forEach(k=>{const i=k.indexOf('/');ops.push(SB.from('content').delete().eq('collection',k.slice(0,i)).eq('id',k.slice(i+1)))})}
  const res=await Promise.all(ops),bad=res.find(r=>r&&r.error);if(bad)throw bad.error;
  if(cnow){SNAP.c={};Object.entries(cnow).forEach(([k,r])=>SNAP.c[k]=r._k);SNAP.hasSite=true}
  SNAP.d=[...d];SNAP.s={...S};db.users.filter(u=>!u._lb).forEach(u=>SNAP.u[u.id]=jstr([u.name,u.av,u.role]));
 }catch(e){toast('Gagal menyimpan ke server: '+(e.message||e))}
}
async function toStore(d,k,ext){if(!SB||!me)return d;try{const b=await (await fetch(d)).blob(),p=`${me.id}/${Date.now()}-${k}.${ext||'jpg'}`,{error}=await SB.storage.from('media').upload(p,b,{contentType:b.type||'image/jpeg'});if(error)throw error;return SB.storage.from('media').getPublicUrl(p).data.publicUrl}catch(er){toast('Upload gagal: '+(er.message||er));return d}}
async function sbLogin(){const e=$('#au').value.trim(),p=$('#ap').value;if(!e||!p)return toast('Isi email dan kata sandi');const{data,error}=await SB.auth.signInWithPassword({email:e,password:p});if(error)return toast('Email atau kata sandi salah');try{await afterAuth(data.user.id);location.hash='#/dash'}catch(er){toast(er.message||er)}}
async function sbReg(){const n=$('#an').value.trim(),e=$('#au').value.trim(),p=$('#ap').value;if(!n||!e)return toast('Lengkapi data');if(p.length<6)return toast('Kata sandi minimal 6 karakter');const{data,error}=await SB.auth.signUp({email:e,password:p,options:{data:{name:n}}});if(error)return toast(error.message);if(data.session){try{await afterAuth(data.user.id);location.hash='#/dash'}catch(er){toast(er.message||er)}}else toast('Pendaftaran berhasil. Cek email untuk konfirmasi, lalu masuk.')}
