-- رسائل المجلس المصغر (تلقائية يومياً + رسالة الآن للأعضاء الحاليين)
CREATE OR REPLACE FUNCTION public.crown_court(p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare old_king uuid; new_king uuid; kname text; kg text; og text; m uuid := maester_id(); top_inf bigint; shift int := 0; r record; had_old boolean;
begin
  perform pg_advisory_xact_lock(hashtext('crown_court'));
  if not p_force and exists (select 1 from court_meta where crowned_on >= muscat_today()) then return; end if;
  select king into old_king from court_meta where k = 1;
  select max(influence) into top_inf from profiles where not is_admin and not banned;
  if coalesce(top_inf, 0) < gs('king_min') then shift := 1; end if;
  create temp table if not exists _old_court (id uuid, rk int) on commit drop;
  delete from _old_court; insert into _old_court select id, rk from court_snapshot;
  had_old := exists (select 1 from _old_court);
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
  -- رسائل المجلس المصغر
  if had_old then
    for r in select n.id, n.rk, p.gender, p.family_code, t.title_m, t.title_f from court_snapshot n join profiles p on p.id = n.id join titles t on t.rank = n.rk
             where n.rk in (2,3,5,6,7,8,9) and n.rk is distinct from (select o.rk from _old_court o where o.id = n.id) loop
      perform maester_letter(r.id, '§lord:' || jsonb_build_object('gain', true, 'k', 'court', 'family', r.family_code,
        'title', case when r.gender = 'f' then r.title_f else r.title_m end,
        'text', case when r.gender = 'f' then 'كنتِ من أكثر الكتّاب في الممالك خلال الشهر الأخير، فجلستِ في المجلس المصغر بلقب «' || r.title_f || '». ولكِ أن تصوّتي على مراسيم الملك.'
                     else 'كنتَ من أكثر الكتّاب في الممالك خلال الشهر الأخير، فجلستَ في المجلس المصغر بلقب «' || r.title_m || '». ولك أن تصوّت على مراسيم الملك.' end)::text);
    end loop;
    for r in select o.id, p.gender, p.family_code from _old_court o join profiles p on p.id = o.id
             where o.rk in (2,3,5,6,7,8,9) and not exists (select 1 from court_snapshot n where n.id = o.id and n.rk in (1,2,3,5,6,7,8,9)) loop
      perform maester_letter(r.id, '§lord:' || jsonb_build_object('gain', false, 'k', 'court', 'family', r.family_code, 'fam', 'المجلس المصغر',
        'text', case when r.gender = 'f' then 'خرجتِ من المجلس المصغر، إذ سبقكِ غيركِ في الكتابة خلال الشهر الأخير. ومقاعد المجلس تعود لمن يواصل الكتابة.'
                     else 'خرجتَ من المجلس المصغر، إذ سبقك غيرك في الكتابة خلال الشهر الأخير. ومقاعد المجلس تعود لمن يواصل الكتابة.' end)::text);
    end loop;
  end if;
end $function$;

do $$
declare r record;
begin
  for r in select n.id, p.gender, p.family_code, t.title_m, t.title_f from court_snapshot n join profiles p on p.id = n.id join titles t on t.rank = n.rk
           where n.rk in (2,3,5,6,7,8,9) loop
    perform maester_letter(r.id, '§lord:' || jsonb_build_object('gain', true, 'k', 'court', 'family', r.family_code,
      'title', case when r.gender = 'f' then r.title_f else r.title_m end,
      'text', case when r.gender = 'f' then 'كنتِ من أكثر الكتّاب في الممالك خلال الشهر الأخير، فجلستِ في المجلس المصغر بلقب «' || r.title_f || '». ولكِ أن تصوّتي على مراسيم الملك.'
                   else 'كنتَ من أكثر الكتّاب في الممالك خلال الشهر الأخير، فجلستَ في المجلس المصغر بلقب «' || r.title_m || '». ولك أن تصوّت على مراسيم الملك.' end)::text);
  end loop;
end $$;
select count(*) as "رسائل المجلس" from direct_messages where body like '§lord:%"court"%' and created_at > now() - interval '1 minute';
