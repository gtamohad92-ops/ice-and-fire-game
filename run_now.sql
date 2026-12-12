-- شغّل هذا الملف كاملاً مرة واحدة (يشمل الخطوتين 3 و4)
-- الخطوة 3: نشر تلقائي ومكافأة تلقائية، وإخفاء قيم المكافآت عن اللاعبين

-- النشر والمكافأة تلقائياً عند كتابة المقال
create or replace function articles_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare words text[]; n int; uniq int; r bigint; today_count int;
begin
  if (select count(*) from articles where author_id = auth.uid() and created_at > now() - interval '1 day') >= 5 then
    raise exception 'وصلت إلى الحد اليومي: 5 مقالات في اليوم';
  end if;
  new.author_id := auth.uid();
  new.title := trim(new.title);
  new.body := trim(new.body);
  if char_length(new.title) < 3 or char_length(new.title) > 120 then
    raise exception 'العنوان من 3 إلى 120 حرفاً';
  end if;
  if char_length(new.body) > 40000 then
    raise exception 'المقال طويل جداً';
  end if;

  words := regexp_split_to_array(lower(new.body), '\s+');
  n := coalesce(array_length(words, 1), 0);
  select count(distinct w) into uniq from unnest(words) w;

  r := case when n > 1000 then 147 when n >= 500 then 98 when n >= 200 then 49 else 0 end;

  -- منع الغش: كلام مكرر (أقل من 40% كلمات مختلفة) لا يُكافأ
  if n > 0 and uniq < n * 0.4 then r := 0; end if;

  -- مقالان مكافآن فقط خلال 24 ساعة
  select count(*) into today_count from articles
  where author_id = auth.uid() and reward_stars > 0 and created_at > now() - interval '1 day';
  if today_count >= 2 then r := 0; end if;

  new.word_count := n;
  new.status := 'approved';
  new.reward_stars := r;
  new.like_reward_stars := 0;
  new.best_award := false;
  new.created_at := now();
  new.approved_at := now();
  return new;
end $$;

create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.reward_stars > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars where id = new.author_id;
  end if;
  return new;
end $$;

drop trigger if exists trg_articles_after_insert on articles;
create trigger trg_articles_after_insert after insert on articles
for each row execute function articles_after_insert();

drop policy if exists "write own article" on articles;
create policy "write own article" on articles for insert with check (author_id = auth.uid());

-- المايستر يحذف مقالاً مخالفاً ويسترجع ما صُرف عليه
create or replace function remove_article(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  update profiles set treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars
      - case when a.best_award then 2940 else 0 end)
  where id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
end $$;

grant execute on function remove_article(bigint) to authenticated;

-- إخفاء قيم المكافآت عن اللاعبين
revoke select on articles from anon, authenticated;
grant select (id, author_id, title, body, word_count, status, created_at, approved_at, best_award)
  on articles to anon, authenticated;

-- نشر أي مقالات كانت بانتظار المراجعة (بدون مكافأة)
update articles set status = 'approved', approved_at = now() where status = 'pending';

-- الخطوة 4: العائلات ورمزيات الدخول
-- تنبيه: هذا الملف يحذف حسابات التجربة الحالية ومقالاتها

-- حذف حسابات التجربة
delete from auth.users;

-- جدول العائلات
create table if not exists families (
  code text primary key check (code ~ '^house_[a-z_]+$'),
  name_ar text unique not null,
  region text not null,
  sort int not null default 1000,
  created_at timestamptz not null default now()
);
alter table families enable row level security;
drop policy if exists "families readable" on families;
create policy "families readable" on families for select using (true);
grant select on families to anon, authenticated;

insert into families (code, name_ar, region, sort) values
('house_umber','آل أمبر','الشمال',1),
('house_bolton','آل بولتون','الشمال',2),
('house_tallhart','آل تالهارت','الشمال',3),
('house_glover','آل جلوڤر','الشمال',4),
('house_dustin','آل داستن','الشمال',5),
('house_reed','آل ريد','الشمال',6),
('house_ryswell','آل ريزويل','الشمال',7),
('house_stark','آل ستارك','الشمال',8),
('house_cerwyn','آل سروين','الشمال',9),
('house_flint','آل فلينت','الشمال',10),
('house_karstark','آل كارستارك','الشمال',11),
('house_locke','آل لوك','الشمال',12),
('house_manderly','آل ماندرلي','الشمال',13),
('house_mormont','آل مورمونت','الشمال',14),
('house_hornwood','آل هورنوود','الشمال',15),
('house_cassel','آل كاسل','الشمال',16),
('house_hayford','آل هايفورد','أراضي التاج',17),
('house_massey','آل ماسي','أراضي التاج',18),
('house_velaryon','آل ڤيلاريون','أراضي التاج',19),
('house_celtigar','آل سيلتجار','أراضي التاج',20),
('house_sunglass','آل سنجلاص','أراضي التاج',21),
('house_stokeworth','آل ستوكوورث','أراضي التاج',22),
('house_rosby','آل روزبي','أراضي التاج',23),
('house_darklyn','آل داركلين','أراضي التاج',24),
('house_targaryen','آل تارجارين','أراضي التاج',25),
('house_bar_emmon','آل بار إيمون','أراضي التاج',26),
('house_blackfyre','آل بلاكفاير','أراضي التاج',27),
('house_whent','آل وينت','أراضي الثالوث',28),
('house_mooton','آل موتون','أراضي الثالوث',29),
('house_mallister','آل ماليستر','أراضي الثالوث',30),
('house_frey','آل فراي','أراضي الثالوث',31),
('house_smallwood','آل سمولوود','أراضي الثالوث',32),
('house_darry','آل داري','أراضي الثالوث',33),
('house_tully','آل تلي','أراضي الثالوث',34),
('house_blackwood','آل بلاكوود','أراضي الثالوث',35),
('house_bracken','آل براكن','أراضي الثالوث',36),
('house_butterwell','آل بترويل','أراضي الثالوث',37),
('house_mudd','آل مود','أراضي الثالوث',38),
('house_strong','آل سترونج','أراضي الثالوث',39),
('house_morrigen','آل موريجن','أراضي العاصفة',40),
('house_connington','آل كونيجتون','أراضي العاصفة',41),
('house_selmy','آل سيلمي','أراضي العاصفة',42),
('house_swann','آل سوان','أراضي العاصفة',43),
('house_dondarrion','آل دونداريون','أراضي العاصفة',44),
('house_trant','آل ترانت','أراضي العاصفة',45),
('house_tarth','آل تارث','أراضي العاصفة',46),
('house_penrose','آل پنروز','أراضي العاصفة',47),
('house_baratheon','آل باراثيون','أراضي العاصفة',48),
('house_estermont','آل إيسترومنت','أراضي العاصفة',49),
('house_seaworth','آل سيوورث','أراضي العاصفة',50),
('house_hoare','آل هور','جزر الحديد',51),
('house_harlaw','آل هارلو','جزر الحديد',52),
('house_volmark','آل ڤولمارك','جزر الحديد',53),
('house_farwynd','آل فارويند','جزر الحديد',54),
('house_sunderly','آل سندرلي','جزر الحديد',55),
('house_drumm','آل درم','جزر الحديد',56),
('house_goodbrother','آل جودبراذر','جزر الحديد',57),
('house_greyjoy','آل جرايچوي','جزر الحديد',58),
('house_botley','آل بوتلي','جزر الحديد',59),
('house_blacktyde','آل بلاكتايد','جزر الحديد',60),
('house_yronwood','آل يورنوود','دورن',61),
('house_wyl','آل ويل','دورن',62),
('house_manwoody','آل مانوودي','دورن',63),
('house_martell','آل مارتل','دورن',64),
('house_fowler','آل فاولر','دورن',65),
('house_dayne','آل داين','دورن',66),
('house_dalt','آل دالت','دورن',67),
('house_toland','آل تولاند','دورن',68),
('house_blackmont','آل بلاكمونت','دورن',69),
('house_uller','آل أولر','دورن',70),
('house_westerling','آل ويسترلينج','أراضي الغرب',71),
('house_lefford','آل ليفورد','أراضي الغرب',72),
('house_lannister','آل لانستر','أراضي الغرب',73),
('house_crakehall','آل كرايكهول','أراضي الغرب',74),
('house_farman','آل فارمن','أراضي الغرب',75),
('house_swyft','آل سويفت','أراضي الغرب',76),
('house_reyne','آل راين','أراضي الغرب',77),
('house_tarbeck','آل تاربك','أراضي الغرب',78),
('house_plumm','آل پلوم','أراضي الغرب',79),
('house_brax','آل براكس','أراضي الغرب',80),
('house_clegane','آل كليجاين','أراضي الغرب',81),
('house_marbrand','آل ماربراند','أراضي الغرب',82),
('house_hightower','آل هايتاور','منطقة المرعى',83),
('house_florent','آل فلورنت','منطقة المرعى',84),
('house_redwyne','آل ريدواين','منطقة المرعى',85),
('house_rowan','آل روان','منطقة المرعى',86),
('house_tarly','آل تارلي','منطقة المرعى',87),
('house_peake','آل پيك','منطقة المرعى',88),
('house_ball','آل بول','منطقة المرعى',89),
('house_oakheart','آل أوكهارت','منطقة المرعى',90),
('house_ashford','آل أشفورد','منطقة المرعى',91),
('house_beesbury','آل بيزبري','منطقة المرعى',92),
('house_caswell','آل كازويل','منطقة المرعى',93),
('house_tyrell','آل تايرل','منطقة المرعى',94),
('house_gardener','آل جاردنر','منطقة المرعى',95),
('house_osgrey','آل أوزجري','منطقة المرعى',96),
('house_webber','آل وبر','منطقة المرعى',97),
('house_waynwood','آل واينوود','وادي آرن',98),
('house_hardyng','آل هاردينج','وادي آرن',99),
('house_corbray','آل كوربراي','وادي آرن',100),
('house_sunderland','آل سندرلاند','وادي آرن',101),
('house_royce','آل رويس','وادي آرن',102),
('house_redfort','آل ريدفورت','وادي آرن',103),
('house_grafton','آل جرافتون','وادي آرن',104),
('house_tollett','آل توليت','وادي آرن',105),
('house_templeton','آل تمبلتون','وادي آرن',106),
('house_arryn','آل آرن','وادي آرن',107),
('house_baelish','آل بيليش','وادي آرن',108)
on conflict (code) do nothing;

-- حقول اللاعب الجديدة
alter table profiles add column if not exists first_name text;
alter table profiles add column if not exists family_code text references families(code);
alter table profiles add column if not exists member_no int;
alter table profiles add column if not exists login_code text unique;

-- العائلات مع عدد أعضائها (للقائمة المنسدلة)
create or replace function families_with_counts()
returns table(code text, name_ar text, region text, sort int, members int)
language sql security definer stable set search_path = public as $$
  select f.code, f.name_ar, f.region, f.sort,
         (select count(*)::int from profiles p where p.family_code = f.code)
  from families f order by f.sort, f.name_ar
$$;
grant execute on function families_with_counts() to anon, authenticated;

-- اسم اللاعب الكامل: الاسم الأول + اسم العائلة بدون "آل"
create or replace function full_player_name(p_first text, p_family text) returns text
language sql immutable as $$
  select p_first || ' ' || regexp_replace(p_family, '^آل\s+', '')
$$;

-- فحص التسجيل قبل إنشاء الحساب: يعيد رمزية الدخول التالية أو سبب الرفض
create or replace function check_signup(p_first text, p_family text) returns json
language plpgsql security definer stable set search_path = public as $$
declare fam families; n int; mx int; uname text;
begin
  p_first := trim(p_first);
  if p_first is null or p_first !~ '^[ء-يa-zA-Z]{2,15}$' then
    return json_build_object('ok', false, 'error', 'الاسم الأول كلمة واحدة من 2 إلى 15 حرفاً، بدون أرقام أو رموز');
  end if;
  select * into fam from families where code = p_family;
  if not found then return json_build_object('ok', false, 'error', 'اختر عائلة'); end if;
  select count(*), coalesce(max(member_no), 0) into n, mx from profiles where family_code = p_family;
  if n >= 30 then return json_build_object('ok', false, 'error', 'هذه العائلة ممتلئة (30 لاعباً)، اختر عائلة أخرى'); end if;
  uname := full_player_name(p_first, fam.name_ar);
  if exists (select 1 from profiles where lower(username) = lower(uname)) then
    return json_build_object('ok', false, 'error', 'الاسم «' || uname || '» مأخوذ، اختر اسماً أول آخر');
  end if;
  return json_build_object('ok', true, 'name', uname, 'login_code', p_family || '_' || (mx + 1));
end $$;
grant execute on function check_signup(text, text) to anon, authenticated;

-- هل يوجد مايستر أكبر؟
create or replace function maester_exists() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from profiles where is_admin)
$$;
grant execute on function maester_exists() to anon, authenticated;

-- إنشاء ملف اللاعب عند التسجيل (يتحقق من كل الشروط مرة أخرى في الخادم)
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare fn text; fc text; fam families; n int; mx int; uname text;
begin
  -- حساب المايستر الأكبر: بلا عائلة، ويُنشأ مرة واحدة فقط
  if lower(new.email) = 'grand_maester@players.ice-and-fire-game.app' then
    if exists (select 1 from profiles where is_admin) then raise exception 'maester exists'; end if;
    -- مفتاح سري يعرفه المايستر وحده (المخزّن هنا بصمته فقط، لا المفتاح نفسه)
    if encode(sha256(convert_to(coalesce(new.raw_user_meta_data->>'setup_key',''), 'UTF8')), 'hex')
       <> 'd7c8266e7cd4d3606e41c6455e5327fb648842116e267389ee609193c11ee1d3' then
      raise exception 'invalid setup key';
    end if;
    insert into profiles (id, username, login_code, is_admin)
    values (new.id, 'المايستر الأكبر', 'grand_maester', true);
    return new;
  end if;

  fn := trim(new.raw_user_meta_data->>'first_name');
  fc := new.raw_user_meta_data->>'family_code';
  if fn is null or fn !~ '^[ء-يa-zA-Z]{2,15}$' then raise exception 'invalid first name'; end if;
  select * into fam from families where code = fc for update;
  if not found then raise exception 'family not found'; end if;
  select count(*), coalesce(max(member_no), 0) into n, mx from profiles where family_code = fc;
  if n >= 30 then raise exception 'family full'; end if;
  uname := full_player_name(fn, fam.name_ar);
  if exists (select 1 from profiles where lower(username) = lower(uname)) then raise exception 'name taken'; end if;
  if lower(new.email) <> fc || '_' || (mx + 1) || '@players.ice-and-fire-game.app' then raise exception 'code changed'; end if;

  insert into profiles (id, username, first_name, family_code, member_no, login_code, is_admin)
  values (new.id, uname, fn, fc, mx + 1, fc || '_' || (mx + 1), false);
  insert into armies (user_id, unit, quantity) values (new.id, 'peasants', 10);
  return new;
end $$;

-- المايستر يضيف عائلة جديدة
create or replace function add_family(p_name_ar text, p_name_en text, p_region text) returns text
language plpgsql security definer set search_path = public as $$
declare c text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_name_ar := trim(p_name_ar);
  if p_name_ar !~ '^آل ' then p_name_ar := 'آل ' || p_name_ar; end if;
  c := lower(trim(p_name_en));
  c := regexp_replace(c, '^house\s+', '');
  c := regexp_replace(c, '\s+', '_', 'g');
  if c !~ '^[a-z_]{2,30}$' then raise exception 'الاسم الإنجليزي أحرف إنجليزية فقط'; end if;
  c := 'house_' || c;
  if exists (select 1 from families where code = c or name_ar = p_name_ar) then raise exception 'العائلة موجودة مسبقاً'; end if;
  if coalesce(trim(p_region), '') = '' then raise exception 'اختر المنطقة'; end if;
  insert into families (code, name_ar, region, sort)
  values (c, p_name_ar, trim(p_region), coalesce((select max(sort) from families where region = trim(p_region)), 1000) );
  return c;
end $$;
grant execute on function add_family(text, text, text) to authenticated;
