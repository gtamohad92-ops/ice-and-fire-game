-- شغّل هذا الملف كاملاً مرة واحدة (سيد وسيدة القلعة)
-- الخطوة 18: لقب سيد / سيدة القلعة لمن يتولاها

drop function if exists player_honors();
create or replace function player_honors() returns table(id uuid, court text, lord text, lord_region text, protector boolean, castle_title text)
language sql security definer stable set search_path = public as $$
  with players as (
    select p.id, p.gender, p.influence, p.created_at, p.family_code, f.region,
           (army_power(p.id)).atk + (army_power(p.id)).def as power
    from profiles p left join families f on f.code = p.family_code where not p.is_admin
  ), court as (
    select id, influence, (row_number() over (order by influence desc, created_at))::int as rk from players
  ), lords as (
    select distinct on (region) id, region from players where power > 0 order by region, power desc, created_at
  ), top_family as (
    select code from family_ranking() where rank = 1 and castles > 0
  )
  select p.id,
         (select case when c.influence > 0 then (select case when p.gender = 'f' then t.title_f else t.title_m end from titles t where t.rank = c.rk) end from court c where c.id = p.id),
         (select case when p.gender = 'f' then rt.title_f else rt.title_m end
            from lords l join region_titles rt on rt.region = l.region where l.id = p.id),
         (select l.region from lords l where l.id = p.id),
         p.family_code in (select code from top_family),
         (select case when p.gender = 'f' then 'سيدة ' else 'سيد ' end || c.name_ar from castles c where c.holder_id = p.id)
  from players p
$$;
grant execute on function player_honors() to anon, authenticated;

-- خبر تولّي القلعة بلقب السيد / السيدة
create or replace function claim_castle(p_castle int) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; mydef bigint; hdef bigint;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family is distinct from me.family_code then raise exception 'هذه القلعة ليست لعائلتك'; end if;
  if c.holder_id = me.id then raise exception 'أنت سيد هذه القلعة بالفعل'; end if;
  if exists (select 1 from castles where holder_id = me.id) then raise exception 'أنت سيد قلعة أخرى، تخلَّ عنها أولاً'; end if;
  if c.holder_id is not null then
    select (army_power(me.id)).def into mydef;
    select (army_power(c.holder_id)).def into hdef;
    if mydef <= hdef then raise exception 'سيد القلعة الحالي أقوى منك في الدفاع'; end if;
  end if;
  update castles set holder_id = me.id where id = p_castle;
  insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' أصبحت سيدة ' else ' أصبح سيد ' end || c.name_ar, 'castle');
end $$;
