-- شغّل هذا الملف كاملاً مرة واحدة (عائلة الملك في المرسوم)
-- الخطوة 38: المرسوم يحمل عائلة الملك وشعارها

-- ما يراه اللاعب: المراسيم المعلّقة (للمجلس والملك) والنافذة
create or replace function decrees_for_me() returns json
language plpgsql security definer set search_path = public as $$
declare council boolean; king uuid;
begin
  if auth.uid() is null then return '[]'::json; end if;
  perform resolve_decrees();
  council := auth.uid() in (select council_ids()); king := current_king();
  return coalesce((select json_agg(x order by x.created_at desc) from (
    select d.id, d.kind, d.body, d.region, d.family_code, f.name_ar as family, d.per_player_stars, d.topic, d.status, d.king_name,
           d.created_at, d.votes_until, d.ends_at, d.note, d.council_size,
           (select approve from decree_votes v where v.decree_id = d.id and v.user_id = auth.uid()) as my_vote,
           (select count(*) from decree_votes v where v.decree_id = d.id and v.approve) as yes,
           (select count(*) from decree_votes v where v.decree_id = d.id and not v.approve) as no,
           d.king_id = auth.uid() as mine, kp.family_code as king_family, kf.name_ar as king_family_name, kp.gender as king_gender
    from royal_decrees d left join families f on f.code = d.family_code
    left join profiles kp on kp.id = d.king_id left join families kf on kf.code = kp.family_code
    where d.created_at > now() - interval '120 days'
      and (d.status in ('active','done') or (d.status = 'pending' and (council or d.king_id = auth.uid())) or d.king_id = auth.uid())
  ) x), '[]'::json);
end $$;
grant execute on function decrees_for_me() to authenticated;

select 'تم' as "النتيجة";
