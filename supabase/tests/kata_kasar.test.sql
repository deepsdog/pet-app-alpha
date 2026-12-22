-- 0.6.4 (migration 017): kata kasar ditolak di nama & teks publik.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select no_plan();

create function pg_temp.act(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'is_anonymous', false)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;

-- 1. Fungsi pola: daftar uji dari tool/kata_kasar/daftar.json.
select ok(public.mengandung_kata_kasar('kontol', 'teks'), 'ditolak: kontol');
select ok(public.mengandung_kata_kasar('K0nt0l', 'teks'), 'ditolak: K0nt0l');
select ok(public.mengandung_kata_kasar('k.o.n.t.o.l', 'teks'), 'ditolak: k.o.n.t.o.l');
select ok(public.mengandung_kata_kasar('k o n t o l', 'teks'), 'ditolak: k o n t o l');
select ok(public.mengandung_kata_kasar('a5u', 'teks'), 'ditolak: a5u');
select ok(public.mengandung_kata_kasar('4su', 'teks'), 'ditolak: 4su');
select ok(public.mengandung_kata_kasar('t4i', 'teks'), 'ditolak: t4i');
select ok(public.mengandung_kata_kasar('bangsaaat', 'teks'), 'ditolak: bangsaaat');
select ok(public.mengandung_kata_kasar('b4ngs4t', 'teks'), 'ditolak: b4ngs4t');
select ok(public.mengandung_kata_kasar('f*ck', 'teks'), 'ditolak: f*ck');
select ok(public.mengandung_kata_kasar('fvck', 'teks'), 'ditolak: fvck');
select ok(public.mengandung_kata_kasar('goblokkk', 'teks'), 'ditolak: goblokkk');
select ok(public.mengandung_kata_kasar('dasar anjing', 'teks'), 'ditolak: dasar anjing');
select ok(public.mengandung_kata_kasar('dasar  b4bi', 'teks'), 'ditolak: dasar  b4bi');
select ok(public.mengandung_kata_kasar('jancuk', 'teks'), 'ditolak: jancuk');
select ok(public.mengandung_kata_kasar('asu lu', 'teks'), 'ditolak: asu lu');
select ok(public.mengandung_kata_kasar('si tai', 'teks'), 'ditolak: si tai');
select ok(public.mengandung_kata_kasar('kntl', 'teks'), 'ditolak: kntl');
select ok(public.mengandung_kata_kasar('anak haram', 'teks'), 'ditolak: anak haram');
select ok(public.mengandung_kata_kasar('pukimak', 'teks'), 'ditolak: pukimak');
select ok(public.mengandung_kata_kasar('Ngentot', 'teks'), 'ditolak: Ngentot');
select ok(public.mengandung_kata_kasar('bitch', 'teks'), 'ditolak: bitch');
select ok(public.mengandung_kata_kasar('sh1t', 'teks'), 'ditolak: sh1t');
select ok(public.mengandung_kata_kasar('idiot!', 'teks'), 'ditolak: idiot!');
select ok(not public.mengandung_kata_kasar('Pantai Indah Kapuk', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Pantai Indah Kapuk');
select ok(not public.mengandung_kata_kasar('asuransi jiwa', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): asuransi jiwa');
select ok(not public.mengandung_kata_kasar('kasur busa', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): kasur busa');
select ok(not public.mengandung_kata_kasar('masuk sekarang', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): masuk sekarang');
select ok(not public.mengandung_kata_kasar('Taiwan', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Taiwan');
select ok(not public.mengandung_kata_kasar('santai saja', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): santai saja');
select ok(not public.mengandung_kata_kasar('petai', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): petai');
select ok(not public.mengandung_kata_kasar('Shih Tzu', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Shih Tzu');
select ok(not public.mengandung_kata_kasar('shitzu lucu', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): shitzu lucu');
select ok(not public.mengandung_kata_kasar('cumi goreng', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): cumi goreng');
select ok(not public.mengandung_kata_kasar('class', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): class');
select ok(not public.mengandung_kata_kasar('grape', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): grape');
select ok(not public.mengandung_kata_kasar('pelerai', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): pelerai');
select ok(not public.mengandung_kata_kasar('Scunthorpe', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Scunthorpe');
select ok(not public.mengandung_kata_kasar('analisis', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): analisis');
select ok(not public.mengandung_kata_kasar('Bang Satria', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Bang Satria');
select ok(not public.mengandung_kata_kasar('Pantekosta', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Pantekosta');
select ok(not public.mengandung_kata_kasar('perekat', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): perekat');
select ok(not public.mengandung_kata_kasar('perekam', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): perekam');
select ok(not public.mengandung_kata_kasar('begonia', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): begonia');
select ok(not public.mengandung_kata_kasar('ASUS', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): ASUS');
select ok(not public.mengandung_kata_kasar('Kucing Oren', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Kucing Oren');
select ok(not public.mengandung_kata_kasar('Budi Santoso', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Budi Santoso');
select ok(not public.mengandung_kata_kasar('rekon tolong', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): rekon tolong');
select ok(not public.mengandung_kata_kasar('tahi lalat', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): tahi lalat');
select ok(not public.mengandung_kata_kasar('Mochi', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Mochi');
select ok(not public.mengandung_kata_kasar('Si Belang', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Si Belang');
select ok(not public.mengandung_kata_kasar('Komunitas RT 05', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Komunitas RT 05');
select ok(not public.mengandung_kata_kasar('cocker spaniel', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): cocker spaniel');
select ok(not public.mengandung_kata_kasar('kasus', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): kasus');
select ok(not public.mengandung_kata_kasar('Bu Titi', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Bu Titi');
select ok(not public.mengandung_kata_kasar('petikan', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): petikan');
select ok(not public.mengandung_kata_kasar('Komunitas Pecinta Anjing', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): Komunitas Pecinta Anjing');
select ok(not public.mengandung_kata_kasar('anjingku lucu', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): anjingku lucu');
select ok(not public.mengandung_kata_kasar('babi hutan masuk kampung', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): babi hutan masuk kampung');
select ok(not public.mengandung_kata_kasar('ada monyet di atap', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): ada monyet di atap');
select ok(not public.mengandung_kata_kasar('anjir', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): anjir');
select ok(not public.mengandung_kata_kasar('anjing', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): anjing');
select ok(not public.mengandung_kata_kasar('B4bi', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): B4bi');
select ok(not public.mengandung_kata_kasar('monyet123', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): monyet123');
select ok(not public.mengandung_kata_kasar('anjay', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): anjay');
select ok(not public.mengandung_kata_kasar('ANJ1NG', 'nama'), 'lolos (kata wajar / hewan di Kumpaw): ANJ1NG');
select ok(not public.mengandung_kata_kasar(null), 'null aman');

-- 2. Trigger lewat jalur app (RLS, role authenticated).
insert into auth.users(id, email) values ('a0000000-0000-0000-0000-00000000000a', 'a@example.test');
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select throws_ok($$insert into public.profiles(id, display_name) values ('a0000000-0000-0000-0000-00000000000a', 'K0nt0l')$$, 'P0001', 'Nama mengandung kata kasar atau tidak pantas. Silakan ganti. / The name contains offensive words.', 'profil: nama kasar ditolak');
select lives_ok($$insert into public.profiles(id, display_name) values ('a0000000-0000-0000-0000-00000000000a', 'Pecinta Anjing') on conflict (id) do update set display_name = excluded.display_name$$, 'profil: Pecinta Anjing boleh');
select throws_ok($$update public.profiles set bio = 'dasar b4bi' where id = 'a0000000-0000-0000-0000-00000000000a'$$, 'P0001', null, 'profil: bio kasar ditolak');
select lives_ok($$update public.profiles set bio = 'Suka ke pantai bareng anjing' where id = 'a0000000-0000-0000-0000-00000000000a'$$, 'profil: bio wajar boleh');
select throws_ok($$insert into public.pets(owner_id, name, species) values ('a0000000-0000-0000-0000-00000000000a', 'a5u', 'Dog')$$, 'P0001', null, 'hewan: nama kasar ditolak');
select lives_ok($$insert into public.pets(owner_id, name, species, breed) values ('a0000000-0000-0000-0000-00000000000a', 'Mochi', 'Dog', 'Shih Tzu')$$, 'hewan: Mochi / Shih Tzu boleh');
select throws_ok($$update public.pets set breed = 'b4ngs4t' where name = 'Mochi'$$, 'P0001', null, 'hewan: ras kasar ditolak');
select throws_ok($$select public.create_community('Komunitas Ngentot', 'x')$$, 'P0001', null, 'komunitas: nama kasar ditolak lewat RPC');
select lives_ok($$select public.create_community('Komunitas Anjing Jakarta', 'Main bareng di taman')$$, 'komunitas: nama wajar boleh');
select throws_ok($$select public.create_community('Klub Mochi', 'isinya goblok semua')$$, 'P0001', null, 'komunitas: deskripsi kasar ditolak');
reset role;
-- Baris lama dengan nama kasar (sebelum 017) tetap bisa diubah kolom lain.
alter table public.profiles disable trigger tolak_kata_kasar;
update public.profiles set display_name = 'tolol' where id = 'a0000000-0000-0000-0000-00000000000a';
alter table public.profiles enable trigger tolak_kata_kasar;
select pg_temp.act('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$update public.profiles set bio = 'halo' where id = 'a0000000-0000-0000-0000-00000000000a'$$, 'baris lama: kolom lain tetap bisa diubah');
select throws_ok($$update public.profiles set display_name = 'tolol!!' where id = 'a0000000-0000-0000-0000-00000000000a'$$, 'P0001', null, 'baris lama: nama baru tetap diperiksa');
reset role;

-- 3. Semua tabel yang dijaga punya trigger.
select cmp_ok((select count(*)::int from pg_trigger where tgname = 'tolak_kata_kasar' and not tgisinternal), '>=', 11, 'minimal 11 tabel dijaga trigger tolak_kata_kasar (13 bila 016 pet hilang sudah ada)');

select * from finish();
rollback;
