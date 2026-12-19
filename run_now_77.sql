-- رسالة آراء القلعة دون ذكر المدة
create or replace function castle_topic_letter() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.category = 'castle' and new.status = 'approved' and exists (select 1 from profiles where id = new.author_id and is_admin) then
    insert into messages (title, body) values ('آراء القلعة',
      'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || new.title || '».' || chr(10) || chr(10)
      || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة.' || chr(10) || chr(10)
      || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
  end if;
  return new;
end $$;
select 'تم' as "رسالة آراء القلعة";
