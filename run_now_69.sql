-- موارد المقال تتدرج مع طوله
create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $function$
declare k int := case when new.topic_id is not null then 2 else 1 end;
begin
  perform inf_tag(case when new.topic_id is not null then 'topic' else 'article' end, new.title);
  if new.reward_stars > 0 or new.influence_total > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars,
                        influence = influence + new.influence_total
    where id = new.author_id;
  end if;
  if new.reward_stars > 0 then
    if new.word_count >= gs('words_long') then perform add_resources(new.author_id, 8 * k, 5 * k, 8 * k, 1 * k);
    elsif new.word_count >= gs('words_mid') then perform add_resources(new.author_id, 5 * k, 3 * k, 5 * k, 0);
    else perform add_resources(new.author_id, 3 * k, 2 * k, 3 * k, 0); end if;
  end if;
  return new;
end $function$;
select 'تم' as "موارد المقالات";
