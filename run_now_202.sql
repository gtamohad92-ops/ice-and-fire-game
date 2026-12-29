-- مسودات المقالات: حتى 5 مسودات لكل لاعب، محفوظة في اللعبة، ومعها عدد الضغطات للمراقبة
create table if not exists article_drafts (id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade,
  title text not null default '', body text not null default '', category text, keys int not null default 0,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create index if not exists article_drafts_u on article_drafts (user_id, updated_at desc);
alter table article_drafts enable row level security;
revoke all on article_drafts from anon, authenticated;

create or replace function my_drafts() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', id, 'title', title, 'category', category, 'updated_at', updated_at,
    'words', coalesce(array_length(regexp_split_to_array(nullif(trim(body), ''), '\s+'), 1), 0), 'excerpt', left(regexp_replace(body, '\s+', ' ', 'g'), 140)) order by updated_at desc), '[]'::json)
  from article_drafts where user_id = auth.uid() $$;
create or replace function get_draft(p_id bigint) returns json language sql stable security definer set search_path = public as $$
  select json_build_object('id', id, 'title', title, 'body', body, 'category', category, 'keys', keys) from article_drafts where id = p_id and user_id = auth.uid() $$;
create or replace function save_draft(p_id bigint, p_title text, p_body text, p_category text, p_keys int) returns bigint
language plpgsql security definer set search_path = public as $$
declare u uuid := auth.uid(); i bigint;
begin
  if u is null then raise exception 'غير مسموح'; end if;
  if length(coalesce(p_body, '')) > 60000 or length(coalesce(p_title, '')) > 200 then raise exception 'المسودة أطول من المسموح'; end if;
  if p_id is not null then
    update article_drafts set title = coalesce(p_title, ''), body = coalesce(p_body, ''), category = p_category, keys = greatest(0, coalesce(p_keys, 0)), updated_at = now()
      where id = p_id and user_id = u returning id into i;
    if i is not null then return i; end if;
  end if;
  if (select count(*) from article_drafts where user_id = u) >= 5 then raise exception 'لديك 5 مسودات، وهي أقصى عدد. احذف واحدة لتحفظ مسودة جديدة'; end if;
  insert into article_drafts (user_id, title, body, category, keys) values (u, coalesce(p_title, ''), coalesce(p_body, ''), p_category, greatest(0, coalesce(p_keys, 0))) returning id into i;
  return i;
end $$;
create or replace function delete_draft(p_id bigint) returns void language sql security definer set search_path = public as $$
  delete from article_drafts where id = p_id and user_id = auth.uid() $$;
grant execute on function my_drafts(), get_draft(bigint), save_draft(bigint, text, text, text, int), delete_draft(bigint) to authenticated;

select 'تم' as "مسودات المقالات";
