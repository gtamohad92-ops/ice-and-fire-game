-- حذف عائلة آل هور وقلعتها أوركمونت نهائياً
-- يتوقف دون أي حذف إن وُجد لاعب من آل هور، ويذكر اسمه
do $$
declare names text;
begin
  select string_agg(username, '، ') into names from profiles where family_code = 'house_hoare';
  if names is not null then
    raise exception 'لم يُحذف شيء: يوجد لاعبون من آل هور: %', names;
  end if;
end $$;

delete from castles where home_family = 'house_hoare' or owner_family = 'house_hoare' or name_ar = 'أوركمونت';
delete from families where code = 'house_hoare';

select (select count(*) from families) as "عدد العائلات", (select count(*) from castles) as "عدد القلاع";
