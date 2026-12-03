-- Jadikan sebuah akun sebagai ADMIN.
-- Langkah: (1) buat akun di Authentication > Users > Add user (isi email + kata sandi),
--          (2) ganti email di bawah dengan email akun itu, (3) Run.
update public.profiles
set role = 'admin'
where id = (select id from auth.users where email = 'GANTI-DENGAN-EMAIL-ADMIN@contoh.com');

-- Cek hasilnya:
select p.id, u.email, p.role from public.profiles p join auth.users u on u.id = p.id where p.role = 'admin';
