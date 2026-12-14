-- شغّل هذا الملف كاملاً مرة واحدة (فئات المقالات)
-- الخطوة 21: فئات المقالات
alter table articles add column if not exists category text not null default 'castle';
alter table articles drop constraint if exists articles_category_check;
alter table articles add constraint articles_category_check
  check (category in ('theories', 'houses', 'characters', 'chapters', 'castle'));
create index if not exists articles_category_idx on articles (category, approved_at desc);

revoke select on articles from anon, authenticated;
grant select (id, author_id, title, body, word_count, status, created_at, approved_at, best_award, topic_id, view_count, category)
  on articles to anon, authenticated;
