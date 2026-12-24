-- مقال الأسبوع: الرسالة العامة للجميع تُرسل من قاعدة البيانات مع الاختيار نفسه
create or replace function best_broadcast(p_id bigint, p_title text, p_author text, p_gender text) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into messages (title, body, sender) values ('مقال الأسبوع',
    'السيدات والسادة في ممالك وستروس السبع،' || chr(10) || chr(10) ||
    'وقع اختيار القلعة هذا الأسبوع على مقال «' || p_title || '» ' || case when p_gender = 'f' then 'للكاتبة ' else 'للكاتب ' end || p_author ||
    '، ليكون مقال الأسبوع في عالم الجليد والنار.' || chr(10) || chr(10) ||
    'مقال يستحق أن يُحفظ في مكتبة القلعة، وأن يقرأه أهل الممالك جميعاً. فتهانينا ' || case when p_gender = 'f' then 'لكاتبته' else 'لكاتبه' end ||
    '، وليكن حافزاً لكل من يحمل قلماً.' || chr(10) || chr(10) ||
    'والسباق على مقال الأسبوع القادم بدأ من اليوم.' || chr(10) || chr(10) || 'المايستر الأكبر' || chr(10) || '§art:' || p_id, 'maester');
end $$;

create or replace function award_best_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles; g text; cyc best_cycles; k text; au text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' or a.best_award then raise exception 'لا يمكن منح الجائزة لهذا المقال'; end if;
  select * into cyc from best_cycles where chosen_at is null order by id desc limit 1 for update;
  if cyc.id is not null and a.created_at < cyc.started_at then raise exception 'هذا المقال من فترة سابقة، فلا يدخل سباق هذا الأسبوع'; end if;
  update articles set best_award = true, influence_total = influence_total + 100 where id = p_id;
  perform inf_tag('best', a.title);
  update profiles set treasury_stars = treasury_stars + 2940, influence = influence + 100 where id = a.author_id;
  if cyc.id is not null then update best_cycles set article_id = a.id, chosen_at = now() where id = cyc.id; end if;
  insert into best_cycles (started_at, ends_at) values (now(), now() + interval '7 days');
  select gender into g from profiles where id = a.author_id;
  k := case when g = 'f' then 'كِ' else 'ك' end;
  select username into au from profiles where id = a.author_id;
  perform best_broadcast(a.id, a.title, au, g);
  insert into news (body, kind) values ('مقال الأسبوع: «' || a.title || '» ' || case when g = 'f' then 'للكاتبة ' else 'للكاتب ' end || (select username from profiles where id = a.author_id), 'maester');
  insert into direct_messages (from_id, to_id, body) values (maester_id(), a.author_id, '§gift:' || jsonb_build_object(
    'maester', true, 'stars', 2940, 'wood', 0, 'iron', 0, 'grain', 0, 'horses', 0, 'units', '{}'::jsonb, 'inf', 100, 'best', a.id,
    'note', 'وقع الاختيار على مقال' || k || ' «' || a.title || '» ليكون مقال الأسبوع في عالم الجليد والنار. وقد أُعلن اسم' || k ||
      ' في الممالك السبع، وحُفظ المقال في مكتبة القلعة، وهذه مكافأته تقديراً لما ' || case when g = 'f' then 'كتبتِ' else 'كتبت' end || '.')::text);
end $$;

-- إرسال الرسالة العامة لمقال الأسبوع الأخير إن لم تكن أُرسلت
do $$ declare a articles; au text; g text;
begin
  select ar.* into a from articles ar join best_cycles b on b.article_id = ar.id order by b.chosen_at desc limit 1;
  if a.id is not null and not exists (select 1 from messages where title = 'مقال الأسبوع' and created_at > now() - interval '3 days') then
    select username, gender into au, g from profiles where id = a.author_id;
    perform best_broadcast(a.id, a.title, au, g);
  end if;
end $$;
select 'تم' as "مقال الأسبوع";
