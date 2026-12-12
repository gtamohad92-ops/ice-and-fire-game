-- الخطوة 1: قاعدة البيانات
-- كل العملات تُحفظ بوحدة "النجم" (1 أيل = 7 نجوم، 1 قمر = 49 نجماً، 1 تنين ذهبي = 1470 نجماً)

-- اللاعبون
create table profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null,
  treasury_stars bigint not null default 350,      -- 50 أيلاً
  login_streak int not null default 0,
  last_login_bonus timestamptz,
  is_admin boolean not null default false,
  created_at timestamptz not null default now()
);

-- المقالات
create table articles (
  id bigserial primary key,
  author_id uuid not null references profiles(id) on delete cascade,
  title text not null,
  body text not null,
  word_count int not null default 0,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  reward_stars bigint not null default 0,
  like_reward_stars bigint not null default 0,     -- الحد الأقصى 49 (قمر واحد)
  created_at timestamptz not null default now(),
  approved_at timestamptz
);

-- الإعجابات (إعجاب واحد لكل لاعب على كل مقال)
create table likes (
  article_id bigint references articles(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (article_id, user_id)
);

-- الجيوش
create table armies (
  user_id uuid references profiles(id) on delete cascade,
  unit text not null check (unit in (
    'peasants','spearmen','archers','swordsmen','crossbowmen',
    'light_cavalry','knights','siege','kingsguard','dragon')),
  quantity int not null default 0 check (quantity >= 0),
  primary key (user_id, unit)
);

-- إنشاء حساب اللاعب تلقائياً عند التسجيل مع 10 فلاحين
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, username)
  values (new.id, coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1)));
  insert into armies (user_id, unit, quantity) values (new.id, 'peasants', 10);
  return new;
end; $$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute function handle_new_user();

-- الحماية (RLS)
alter table profiles enable row level security;
alter table articles enable row level security;
alter table likes    enable row level security;
alter table armies   enable row level security;

create policy "profiles readable" on profiles for select using (true);
create policy "articles readable" on articles for select
  using (status = 'approved' or author_id = auth.uid());
create policy "write own article" on articles for insert
  with check (author_id = auth.uid() and status = 'pending');
create policy "likes readable" on likes for select using (true);
create policy "like others only" on likes for insert
  with check (user_id = auth.uid()
    and not exists (select 1 from articles a where a.id = article_id and a.author_id = auth.uid()));
create policy "armies readable" on armies for select using (true);

-- صلاحيات الوصول (أُضيفت بعد الإعداد الأول)
grant usage on schema public to anon, authenticated;
grant select on profiles, articles, likes, armies to anon, authenticated;
grant insert on articles, likes to authenticated;
grant usage on all sequences in schema public to authenticated;
