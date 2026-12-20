-- إرسال رسائل السيادة الآن لكل سيد مملكة وسيد عائلة حالي
do $$
declare r record;
begin
  for r in select l.region, l.id, p.gender, p.family_code, t.title_m, t.title_f
           from region_lords l join profiles p on p.id = l.id left join region_titles t on t.region = l.region loop
    perform maester_letter(r.id, '§lord:' || jsonb_build_object('gain', true, 'k', 'realm', 'family', r.family_code,
      'title', case when r.gender = 'f' then coalesce(r.title_f, 'سيدة ' || r.region) else coalesce(r.title_m, 'سيد ' || r.region) end,
      'text', case when r.gender = 'f' then 'صار جيشكِ أقوى جيوش ' || r.region || '، فصرتِ منذ اليوم ' || coalesce(r.title_f, 'سيدة ' || r.region) || '.'
                   else 'صار جيشك أقوى جيوش ' || r.region || '، فصرت منذ اليوم ' || coalesce(r.title_m, 'سيد ' || r.region) || '.' end)::text);
  end loop;
  for r in select h.family_code, h.id, p.gender, f.name_ar fam,
                  (select c.name_ar from castles c where c.home_family = h.family_code and c.owner_family = h.family_code order by c.sort limit 1) seat
           from family_heads h join profiles p on p.id = h.id join families f on f.code = h.family_code
           where not p.is_admin and not p.banned loop
    perform maester_letter(r.id, '§lord:' || jsonb_build_object('gain', true, 'k', 'head', 'family', r.family_code,
      'title', (case when r.gender = 'f' then 'سيدة ' else 'سيد ' end) || coalesce(r.seat, r.fam),
      'text', case when r.gender = 'f' then 'صار نفوذكِ الأعلى بين ' || r.fam || '، فصرتِ سيدة العائلة'
                     || coalesce('، وتحملين لقب «سيدة ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولكِ أن تفتتحي تحالف العائلة وتعيّني حماة قلاعها.'
                   else 'صار نفوذك الأعلى بين ' || r.fam || '، فصرت سيد العائلة'
                     || coalesce('، وتحمل لقب «سيد ' || r.seat || '» ما دامت العائلة تملك مقرّها', '') || '. ولك أن تفتتح تحالف العائلة وتعيّن حماة قلاعها.' end)::text);
  end loop;
end $$;
select count(*) as "رسائل أُرسلت" from direct_messages where body like '§lord:%' and created_at > now() - interval '1 minute';
