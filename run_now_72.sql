-- سادة الممالك: صاحب أعلى نفوذ من عائلات كل مملكة (عدا الملك)، ويُحسب مع التتويج اليومي
create table if not exists region_lords (region text primary key, id uuid references profiles(id) on delete cascade, influence bigint);
alter table region_lords enable row level security;

create or replace function refresh_region_lords() returns void
language plpgsql security definer set search_path = public as $$
declare k uuid;
begin
  select id into k from court_snapshot where rk = 1;
  delete from region_lords;
  insert into region_lords (region, id, influence)
    select distinct on (f.region) f.region, p.id, p.influence
    from profiles p join families f on f.code = p.family_code
    where not p.is_admin and not p.banned and p.influence > 0 and f.region <> 'أراضي التاج' and p.id is distinct from k
    order by f.region, p.influence desc, p.created_at;
end $$;
revoke execute on function refresh_region_lords() from public, anon, authenticated;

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
  insert into court_snapshot (id, rk, influence)
    select id, rk + shift, influence from (
      select id, influence, (row_number() over (order by influence desc, created_at))::int rk
      from profiles where not is_admin and not banned and influence > 0) x
    where rk + shift <= 12;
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

create or replace function region_lords_list()
returns table(ord int, region text, title text, id uuid, name text, family_code text, family_name text, gender text)
language sql stable security definer set search_path = public as $$
  with r(ord, region, tm, tf) as (values
    (1, 'الشمال', 'حامي الشمال', 'حامية الشمال'),
    (2, 'وادي آرن', 'حامي الشرق', 'حامية الشرق'),
    (3, 'أراضي الغرب', 'حامي الغرب', 'حامية الغرب'),
    (4, 'منطقة المرعى', 'حامي الجنوب', 'حامية الجنوب'),
    (5, 'أراضي الثالوث', 'سيد الثالوث الأعلى', 'سيدة الثالوث العليا'),
    (6, 'جزر الحديد', 'سيد الجزر الحديدية', 'سيدة الجزر الحديدية'),
    (7, 'أراضي العاصفة', 'سيد أراضي العاصفة', 'سيدة أراضي العاصفة'),
    (8, 'دورن', 'أمير دورن', 'أميرة دورن'))
  select r.ord, r.region, case when p.gender = 'f' then r.tf else r.tm end, p.id, p.username, p.family_code, f.name_ar, p.gender
  from r left join region_lords l on l.region = r.region
  left join profiles p on p.id = l.id and not p.banned
  left join families f on f.code = p.family_code
  order by r.ord $$;
grant execute on function region_lords_list() to anon, authenticated;
select refresh_region_lords();
select 'تم' as "سادة الممالك";
