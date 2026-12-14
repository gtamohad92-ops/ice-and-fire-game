-- شغّل هذا الملف مرة واحدة (تقارير المعارك في الرسائل)
-- الخطوة 19: تقارير المعارك تصل في الرسائل من «قائد جيشك»
create table if not exists battle_reads (
  battle_id bigint references battles(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (battle_id, user_id)
);
alter table battle_reads enable row level security;
drop policy if exists "own battle reads" on battle_reads;
create policy "own battle reads" on battle_reads for select using (user_id = auth.uid());
drop policy if exists "mark own battle read" on battle_reads;
create policy "mark own battle read" on battle_reads for insert with check (
  user_id = auth.uid() and exists (select 1 from battles b where b.id = battle_id and auth.uid() in (b.attacker_id, b.defender_id)));
grant select, insert on battle_reads to authenticated;
