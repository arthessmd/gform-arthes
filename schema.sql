-- Jalankan di Supabase > SQL Editor. Aman dijalankan ulang (idempotent). Data lama tetap utuh.
create table if not exists forms(id uuid primary key default gen_random_uuid(), title text not null, event_date date, description text default '', quota int default 0, is_open boolean default true, created_at timestamptz default now());
create table if not exists registrations(id uuid primary key default gen_random_uuid(), form_id uuid references forms on delete cascade, team_name text, leader text, whatsapp text, leader_game_id text, players text[] default '{}', substitutes text[] default '{}', created_at timestamptz default now());
create table if not exists invites(id uuid primary key default gen_random_uuid(), form_id uuid references forms on delete cascade, token text unique, used boolean default false, used_at timestamptz, team_name text, created_at timestamptz default now());
alter table forms add column if not exists group_link_team text default '';
alter table forms add column if not exists group_link_solo text default '';
alter table forms add column if not exists success_note text default '';
alter table forms add column if not exists solo_quota int default 0;
alter table invites add column if not exists kind text not null default 'team';
alter table invites add column if not exists used_by text;
alter table registrations add column if not exists kind text not null default 'team';

-- ===== BARU: pertanyaan form bisa diatur =====
alter table forms add column if not exists fields jsonb;          -- {"team":[...],"solo":[...]}
alter table registrations add column if not exists answers jsonb; -- {"id_pertanyaan":"jawaban"}
create table if not exists app_settings(key text primary key, value jsonb not null); -- template default

-- Form lama otomatis memakai pertanyaan bawaan yang sama seperti sebelumnya
update forms set fields = '{"team":[
{"id":"team_name","label":"Nama tim","type":"text","required":true,"unique":true,"export":"Nama Tim"},
{"id":"leader","label":"Nama leader","type":"text","required":true,"export":"Nama Leader"},
{"id":"whatsapp","label":"No. WhatsApp","type":"tel","required":true,"export":"No. WhatsApp"},
{"id":"game_id","label":"ID game leader","type":"num","required":true,"export":"ID Game Leader"},
{"id":"p1","label":"Nickname pemain 1","type":"text","required":true,"export":"Nickname Pemain 1"},
{"id":"p2","label":"Nickname pemain 2","type":"text","required":true,"export":"Nickname Pemain 2"},
{"id":"p3","label":"Nickname pemain 3","type":"text","required":true,"export":"Nickname Pemain 3"},
{"id":"p4","label":"Nickname pemain 4","type":"text","required":true,"export":"Nickname Pemain 4"},
{"id":"p5","label":"Nickname pemain 5","type":"text","required":true,"export":"Nickname Pemain 5"},
{"id":"subs","label":"Cadangan (pisahkan dengan koma)","type":"text","required":false,"export":"Cadangan"}],
"solo":[
{"id":"name","label":"Nama","type":"text","required":true,"export":"Nama"},
{"id":"game_id","label":"ID game","type":"num","required":true,"unique":true,"export":"ID Game"},
{"id":"whatsapp","label":"No. WhatsApp","type":"tel","required":true,"export":"No. WhatsApp"}]}'::jsonb where fields is null;

-- Pendaftar lama disalin ke format jawaban baru
update registrations set answers = jsonb_strip_nulls(case when kind='solo'
 then jsonb_build_object('name',leader,'game_id',leader_game_id,'whatsapp',whatsapp)
 else jsonb_build_object('team_name',team_name,'leader',leader,'whatsapp',whatsapp,'game_id',leader_game_id,'p1',players[1],'p2',players[2],'p3',players[3],'p4',players[4],'p5',players[5],'subs',nullif(array_to_string(substitutes,', '),'')) end)
where answers is null;

-- ===== Akses (RLS) =====
do $$ declare t text; begin foreach t in array array['forms','registrations','invites','app_settings'] loop
 execute format('alter table %I enable row level security', t);
 execute format('drop policy if exists "akses terbuka" on %I', t);
 execute format('create policy "akses terbuka" on %I for all to anon, authenticated using (true) with check (true)', t);
end loop; end $$;

-- ===== Cek link =====
drop function if exists check_invite(text);
create or replace function check_invite(p_token text) returns json language plpgsql security definer as $$
declare inv invites%rowtype; f forms%rowtype; n int; q int; s text := 'ok';
begin
 select * into inv from invites where token = p_token;
 if not found then return json_build_object('status','invalid'); end if;
 select * into f from forms where id = inv.form_id;
 select count(*) into n from registrations where form_id = f.id and kind = inv.kind;
 q := case when inv.kind = 'solo' then coalesce(f.solo_quota,0) else coalesce(f.quota,0) end;
 if inv.used then s := 'used'; elsif not f.is_open then s := 'closed'; elsif q > 0 and n >= q then s := 'full'; end if;
 return json_build_object('status',s,'kind',inv.kind,'title',f.title,'description',f.description,'quota',q,'count',n,'fields',coalesce(f.fields->inv.kind,'[]'::jsonb));
end $$;

-- ===== Kirim pendaftaran: validasi sesuai pertanyaan form, kuota, duplikat, lalu tandai link terpakai =====
drop function if exists submit_registration(text,text,text,text,text,text[],text[]);
drop function if exists submit_registration(text,jsonb);
create or replace function submit_registration(p_token text, p_answers jsonb) returns json language plpgsql security definer as $$
declare inv invites%rowtype; f forms%rowtype; n int; q int; fld jsonb; v text; ans jsonb := '{}'; who text; k text;
begin
 select * into inv from invites where token = p_token for update;
 if not found then return json_build_object('status','invalid'); end if;
 if inv.used then return json_build_object('status','used'); end if;
 select * into f from forms where id = inv.form_id;
 if not f.is_open then return json_build_object('status','closed'); end if;
 select count(*) into n from registrations where form_id = f.id and kind = inv.kind;
 q := case when inv.kind = 'solo' then coalesce(f.solo_quota,0) else coalesce(f.quota,0) end;
 if q > 0 and n >= q then return json_build_object('status','full'); end if;
 for fld in select value from jsonb_array_elements(coalesce(f.fields->inv.kind,'[]'::jsonb)) loop
  k := fld->>'id'; v := left(trim(coalesce(p_answers->>k,'')),500);
  if v = '' then
   if coalesce((fld->>'required')::boolean,false) then return json_build_object('status','incomplete','field',fld->>'label'); end if;
  else
   if coalesce((fld->>'unique')::boolean,false) and exists(select 1 from registrations where form_id = f.id and kind = inv.kind and lower(trim(answers->>k)) = lower(v)) then
    return json_build_object('status','duplicate','field',fld->>'label'); end if;
   ans := ans || jsonb_build_object(k,v);
  end if;
 end loop;
 who := coalesce(ans->>'team_name', ans->>'name', (select value from jsonb_each_text(ans) limit 1), '-');
 insert into registrations(form_id,kind,team_name,leader,whatsapp,leader_game_id,players,answers)
  values (f.id,inv.kind,ans->>'team_name',coalesce(ans->>'leader',ans->>'name'),ans->>'whatsapp',ans->>'game_id',array_remove(array[ans->>'p1',ans->>'p2',ans->>'p3',ans->>'p4',ans->>'p5'],null),ans);
 update invites set used = true, used_at = now(), used_by = who, team_name = who where id = inv.id;
 return json_build_object('status','ok','who',who,'group_link',case when inv.kind='solo' then f.group_link_solo else f.group_link_team end,'note',f.success_note);
end $$;

grant execute on function check_invite(text) to anon, authenticated;
grant execute on function submit_registration(text,jsonb) to anon, authenticated;
