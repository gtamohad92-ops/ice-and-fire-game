-- السيادة: العائلات بالنفوذ، الممالك بالقوة العسكرية، المجلس المصغر بالكتابة (يغني عن الملف 101)
create table if not exists lords_meta (k int primary key);
alter table lords_meta enable row level security;
create or replace function refresh_region_lords() returns void
language plpgsql security definer set search_path = public as $$
declare k uuid; r record; first_rl boolean; first_fh boolean;
begin
    create temp table if not exists _old_rl (region text, id uuid) on commit drop;
  create temp table if not exists _old_fh (family_code text, id uuid) on commit drop;
  delete from _old_rl; delete from _old_fh;
  insert into _old_rl select region, id from region_lords;
  insert into _old_fh select family_code, id from family_heads;
  first_rl := not exists (select 1 from lords_meta); first_fh := first_rl;

  delete from region_lords;
  insert into region_lords (region, id, influence)
    select distinct on (x.region) x.region, x.id, x.influence from (
      select f.region, p.id, p.influence, p.created_at, (ap.atk + ap.def) pw
      from profiles p join families f on f.code = p.family_code cross join lateral army_power(p.id) ap
      where not p.is_admin and not p.banned and f.region <> 'أراضي التاج') x
    where x.pw > 0
    order by x.region, x.pw desc, x.influence desc, x.created_at;
  delete from family_heads;
  insert into family_heads (family_code, id)
    select distinct on (p.family_code) p.family_code, p.id from profiles p
    where not p.is_admin and not p.banned and p.family_code is not null
    order by p.family_code, p.influence desc, p.created_at;

  -- سادة الممالك
  if not first_rl then
    for r in select n.region, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, t.title_m, t.title_f, np.family_code nfam, op.family_code ofam
             from region_lords n left join _old_rl o on o.region = n.region
             join profiles np on np.id = n.id left join profiles op on op.id = o.id
             left join region_titles t on t.region = n.region
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, '§lord:' || jsonb_build_object('gain', true, 'k', 'realm', 'family', r.nfam,
        'title', case when r.ng = 'f' then coalesce(r.title_f, 'سيدة ' || r.region) else coalesce(r.title_m, 'سيد ' || r.region) end,
        'text', case when r.ng = 'f' then 'صار جيشكِ أقوى جيوش ' || r.region || '، فصرتِ منذ اليوم ' || coalesce(r.title_f, 'سيدة ' || r.region) || '.'
        else 'صار جيشك أقوى جيوش ' || r.region || '، فصرت منذ اليوم ' || coalesce(r.title_m, 'سيد ' || r.region) || '.' end)::text);
      if r.old_id is not null then
        perform maester_letter(r.old_id, '§lord:' || jsonb_build_object('gain', false, 'k', 'realm', 'family', r.ofam, 'fam', r.region,
          'text', 'انتقلت سيادة ' || r.region || ' إلى ' || r.new_name || '، إذ صار جيش' || case when r.ng = 'f' then 'ها' else 'ه' end || ' أقوى. والسيادة على المملكة لأقوى جيوشها.')::text);
      end if;
    end loop;
  end if;

  -- سادة العائلات
  if not first_fh then
    for r in select n.family_code, n.id new_id, o.id old_id, np.username new_name, np.gender ng, op.gender og, f.name_ar fam,
                    (select c.name_ar from castles c where c.home_family = n.family_code and c.owner_family = n.family_code order by c.sort limit 1) seat
             from family_heads n left join _old_fh o on o.family_code = n.family_code
             join profiles np on np.id = n.id left join profiles op on op.id = o.id join families f on f.code = n.family_code
             where o.id is distinct from n.id loop
      perform maester_letter(r.new_id, '§lord:' || jsonb_build_object('gain', true, 'k', 'head', 'family', r.family_code,
        'title', case when r.seat is not null then (case when r.ng = 'f' then 'سيدة ' else 'سيد ' end) || r.seat else (case when r.ng = 'f' then 'سيدة ' else 'سيد ' end) || r.fam end,
        'text', case when r.ng = 'f' then 'صار نفوذكِ الأعلى بين ' || r.fam || '، فصرتِ سيدة العائلة'
          || coalesce('، وتحملين لقب «سيدة ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولكِ أن تفتتحي تحالف العائلة وتعيّني حماة قلاعها.'
        else 'صار نفوذك الأعلى بين ' || r.fam || '، فصرت سيد العائلة'
          || coalesce('، وتحمل لقب «سيد ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولك أن تفتتح تحالف العائلة وتعيّن حماة قلاعها.' end)::text);
      if r.old_id is not null then
        perform maester_letter(r.old_id, '§lord:' || jsonb_build_object('gain', false, 'k', 'head', 'family', r.family_code, 'fam', r.fam,
          'text', 'انتقلت سيادة ' || r.fam || ' إلى ' || r.new_name || '، إذ صار نفوذ' || case when r.ng = 'f' then 'ها' else 'ه' end || ' أعلى في العائلة. والسيادة تعود لمن يعلو نفوذه.')::text);
      end if;
    end loop;
  end if;
  insert into lords_meta values (1) on conflict do nothing;
end $$;

CREATE OR REPLACE FUNCTION public.crown_court(p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare old_king uuid; new_king uuid; kname text; kg text; og text; m uuid := maester_id(); top_inf bigint; shift int := 0;
begin
  perform pg_advisory_xact_lock(hashtext('crown_court'));
  if not p_force and exists (select 1 from court_meta where crowned_on >= muscat_today()) then return; end if;
  select king into old_king from court_meta where k = 1;
  select max(influence) into top_inf from profiles where not is_admin and not banned;
  if coalesce(top_inf, 0) < gs('king_min') then shift := 1; end if;
  delete from court_snapshot;
  -- العرش لأعلى نفوذاً، وبقية مقاعد البلاط (ومنها المجلس المصغر) لأكثر الكتّاب في آخر 30 يوماً
  if shift = 0 then
    insert into court_snapshot (id, rk, influence)
      select id, 1, influence from profiles where not is_admin and not banned and influence > 0 order by influence desc, created_at limit 1;
  end if;
  insert into court_snapshot (id, rk, influence)
    select id, rk + 1, influence from (
      select p.id, p.influence, (row_number() over (order by
          (select count(*) from articles a where a.author_id = p.id and a.status = 'approved' and a.approved_at > now() - interval '30 days') desc,
          p.influence desc, p.created_at))::int rk
      from profiles p where not p.is_admin and not p.banned and p.influence > 0
        and p.id not in (select id from court_snapshot)) x
    where rk + 1 <= 12;
  select id into new_king from court_snapshot where rk = 1;
  perform refresh_region_lords();
  update court_meta set crowned_on = muscat_today(), crowned_at = now(), king = new_king where k = 1;
  if new_king is distinct from old_king then
    if new_king is not null then
      select username, gender into kname, kg from profiles where id = new_king;
      insert into news (body, kind) values ('تُوِّج' || case when kg = 'f' then 'ت ' else ' ' end || kname || case when kg = 'f' then ' ملكةً' else ' ملكاً' end || ' على الممالك السبع', 'maester');
      if m is not null then
        insert into direct_messages (from_id, to_id, body) values (m, new_king,
          case when kg = 'f' then 'سيدتي، تُوِّجتِ اليوم ملكةً على الممالك السبع، إذ علا نفوذكِ نفوذ كل من فيها. ويُعاد النظر في العرش كل ليلة، فمن تجاوزكِ في النفوذ أخذه منكِ.'
               else 'سيدي، تُوِّجتَ اليوم ملكاً على الممالك السبع، إذ علا نفوذك نفوذ كل من فيها. ويُعاد النظر في العرش كل ليلة، فمن تجاوزك في النفوذ أخذه منك.' end);
      end if;
    elsif old_king is not null then
      insert into news (body, kind) values ('العرش الحديدي شاغر، ولم يبلغ أحد بعدُ ما يؤهله للتاج', 'maester');
    end if;
    if old_king is not null and m is not null and exists (select 1 from profiles where id = old_king and not banned) then
      select gender into og from profiles where id = old_king;
      insert into direct_messages (from_id, to_id, body) values (m, old_king,
        case when new_king is not null then
          case when og = 'f' then 'سيدتي، انتقل العرش الحديدي إلى ' || kname || '، بعد أن علا نفوذ' || case when kg = 'f' then 'ها' else 'ه' end || ' نفوذكِ. ويُعاد النظر في العرش كل ليلة، والسبيل إليه مفتوح.'
               else 'سيدي، انتقل العرش الحديدي إلى ' || kname || '، بعد أن علا نفوذ' || case when kg = 'f' then 'ها' else 'ه' end || ' نفوذك. ويُعاد النظر في العرش كل ليلة، والسبيل إليه مفتوح.' end
        else
          case when og = 'f' then 'سيدتي، خلا العرش الحديدي، إذ لم يعد نفوذكِ يبلغ ما يؤهل للتاج. ويُعاد النظر في العرش كل ليلة، والسبيل إليه مفتوح.'
               else 'سيدي، خلا العرش الحديدي، إذ لم يعد نفوذك يبلغ ما يؤهل للتاج. ويُعاد النظر في العرش كل ليلة، والسبيل إليه مفتوح.' end
        end);
    end if;
  end if;
end $function$;

-- تطبيق القاعدة الجديدة الآن دون رسائل
delete from lords_meta;
select crown_court(true);
select 'تم' as "طرق السيادة";
