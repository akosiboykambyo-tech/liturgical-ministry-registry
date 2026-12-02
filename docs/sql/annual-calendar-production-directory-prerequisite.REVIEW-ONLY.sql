-- REVIEW ONLY. Production directory prerequisite for Calendar; no calendar events or staff grants.
-- Canonical source: main/lib/constants.ts blob 53602a8eb13afdbf182dba9f0ee410302fe3ff19.
-- These names match the existing Financial Stewardship directory contract.
-- Do not run if either directory already exists; reconcile future Finance migrations first.
begin;
do $guard$ begin
 if to_regclass('public.fs_parishes') is not null or to_regclass('public.fs_ministries') is not null then raise exception 'Directory already exists: reconcile before applying';end if;
end $guard$;
create table public.fs_parishes (
 id uuid primary key default gen_random_uuid(),
 canonical_name text not null unique check(length(btrim(canonical_name)) between 3 and 200),
 active boolean not null default true,
 created_at timestamptz not null default now()
);
alter table public.fs_parishes enable row level security;
revoke all on public.fs_parishes from public,anon,authenticated;
insert into public.fs_parishes(canonical_name) values
 ('San Lorenzo & Companion Martyrs Parish'),
 ('St. Clare of Assisi Parish'),
 ('San Exequiel Moreno Parish'),
 ('Nuestra Señora de los Remedios Quasi-Parish'),
 ('San Ildefonso Parish'),
 ('Sagrada Familia Mission Station'),
 ('The Diocesan Shrine and Parish of San Jose de Navotas'),
 ('Pitong Gatang Mission Station'),
 ('Sto. Niño de Pasion Parish'),
 ('Parish of San Roque de Navotas'),
 ('San Andres Mangingisda Mission Station'),
 ('San Bartolome Parish'),
 ('The Diocesan Shrine and Parish of Immaculate Conception'),
 ('St. Jude Thaddeus Mission Station'),
 ('Sto. Niño Mission Station (San Bartolome)'),
 ('Sta. Cruz Parish'),
 ('Our Lady of the Poor Mission Station'),
 ('Exaltation of the Holy Cross Parish'),
 ('Sto. Rosario Parish'),
 ('Divine Mercy Spiritual Renewal Center'),
 ('San Juan Bautista Mission Station'),
 ('San Antonio de Padua Parish'),
 ('Our Lady of Peace Mission Station'),
 ('Nuestro Señor de Longos Mission Station'),
 ('Mary Help of Christians Parish'),
 ('St. Joseph The Workman Parish'),
 ('San Roque Cathedral Parish'),
 ('Sacred Heart of Jesus Mission Station'),
 ('Our Lady of Fatima Mission Station'),
 ('Two Hearts of Jesus & Mary Mission Station'),
 ('San Vicente Ferrer Mission Station'),
 ('Sacred Heart of Jesus Parish (Tugatog)'),
 ('Holy Cross Mission Station'),
 ('Holy Trinity Quasi-Parish'),
 ('Immaculate Heart of Mary Parish'),
 ('Karisma Ville Mission Station'),
 ('Santulan Mission Station'),
 ('Chapel of Our Lady of the Most Holy Rosary'),
 ('St. Gabriel The Archangel Parish'),
 ('Sto. Niño Mission Station (Sacred Heart)'),
 ('Sts. Peter & John Parish'),
 ('Sacred Heart of Jesus Parish (Morning Breeze)'),
 ('Our Lady of Lujan Parish'),
 ('Birhen ng Lourdes Parish'),
 ('Birhen ng Fatima Mission Station'),
 ('St. Francis of Assisi and Sta. Quiteria Parish'),
 ('Our Lady of the Sacred Heart Mission Station'),
 ('The Diocesan Shrine and Parish of Our Lady of Grace'),
 ('Sagrada Familia Parish'),
 ('San Jose Parish'),
 ('San Pancracio Parish'),
 ('Hearts of Jesus and Mary Parish');
create table public.fs_ministries (
 id uuid primary key default gen_random_uuid(),
 canonical_name text not null unique check(length(btrim(canonical_name)) between 3 and 200),
 active boolean not null default true,
 created_at timestamptz not null default now()
);
alter table public.fs_ministries enable row level security;
revoke all on public.fs_ministries from public,anon,authenticated;
insert into public.fs_ministries(canonical_name) values
 ('Mother Butler Guild'),
 ('Ministry of Greeters and Collectors'),
 ('Extraordinary Ministers of Holy Communion'),
 ('Ministry of Lectors and Commentators'),
 ('Ministry of Liturgical Music'),
 ('Ministry of Altar Servers');
do $guard$ begin
 if (select count(*) from public.fs_parishes)<>52 or (select count(*) from public.fs_ministries)<>6 then raise exception 'Canonical seed count mismatch';end if;
end $guard$;
commit;
