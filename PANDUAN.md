# Panduan Smart Academy LMS (GitHub Pages + Supabase)

## A. Coba dulu (Mode Demo)
Buka `index.html` (atau setelah di-GitHub-kan). `js/config.js` kosong = data tersimpan di browser.
Akun demo ada di Bagian "Peran" prompt Anda (Adm / Admin123, dst.). Kotak akun tidak ditampilkan di halaman login.

## B. Supabase (Mode Online)
1. supabase.com > New project.
2. SQL Editor > New query > tempel isi `supabase-setup.sql` > Run (aman dijalankan ulang).
3. Project Settings > API: salin Project URL dan publishable/anon key.
4. Salin `js/config.contoh.js` ke `js/config.js`, isi url dan key. JANGAN pakai service_role / sb_secret_.
5. Buka situs > login Adm > dashboard > Ringkasan > "Isi Data Awal" (sekali saja).
6. Segera ganti sandi akun demo (atau nonaktifkan dengan mengubah perannya).

## C. GitHub Pages
1. Buat repository, upload semua isi folder ini (index.html, js/, ...).
2. Settings > Pages > Deploy from a branch > main > / (root).
3. Buka https://USERNAME.github.io/NAMA-REPO/
4. Saat update: ganti `index.html` saja. Jangan timpa `js/config.js` dan `js/site-data.js` milik Anda.
