-- شغّل هذا الملف كاملاً مرة واحدة (القلاع)
-- الخطوة 16: القلاع + ترتيب العائلات + سادة المناطق + أثر الحرب على النفوذ

-- حذف آل جاردنر (إن لم يكن فيها لاعبون)
delete from families where code = 'house_gardener' and not exists (select 1 from profiles where family_code = 'house_gardener');

create table if not exists castles (
  id serial primary key,
  name_ar text unique not null,
  region text not null,
  home_family text references families(code),
  owner_family text references families(code),
  holder_id uuid references profiles(id) on delete set null,
  captured_at timestamptz,
  sort int not null default 1000
);
create unique index if not exists castles_one_per_holder on castles (holder_id) where holder_id is not null;
alter table castles enable row level security;
drop policy if exists "castles readable" on castles;
create policy "castles readable" on castles for select using (true);
grant select on castles to anon, authenticated;

insert into castles (name_ar, region, home_family, owner_family, sort) values
('وينترفل','الشمال','house_stark','house_stark',1),
('معقل الخوف','الشمال','house_bolton','house_bolton',2),
('الغدران','الشمال','house_ryswell','house_ryswell',3),
('الميناء الأبيض','الشمال','house_manderly','house_manderly',4),
('جزيرة الدببة','الشمال','house_mormont','house_mormont',5),
('كارهولد','الشمال','house_karstark','house_karstark',6),
('ربوة الغابة','الشمال','house_glover','house_glover',7),
('بلدة الروابي','الشمال','house_dustin','house_dustin',8),
('قلعة المياة الرمادية','الشمال','house_reed','house_reed',9),
('قلعة سروين','الشمال','house_cerwyn','house_cerwyn',10),
('برج الأرملة','الشمال','house_flint','house_flint',11),
('القلعة العتيقة','الشمال','house_locke','house_locke',12),
('قلعة هورنوود','الشمال','house_hornwood','house_hornwood',13),
('المستوقد الأخير','الشمال','house_umber','house_umber',14),
('مربع تورين','الشمال','house_tallhart','house_tallhart',15),
('دراجونستون','أراضي التاج','house_targaryen','house_targaryen',16),
('دريفتمارك','أراضي التاج','house_velaryon','house_velaryon',17),
('الحجر الراقص','أراضي التاج','house_massey','house_massey',18),
('الرأس الحاد','أراضي التاج','house_bar_emmon','house_bar_emmon',19),
('وادي الغسق','أراضي التاج','house_darklyn','house_darklyn',20),
('قلعة روزبي','أراضي التاج','house_rosby','house_rosby',21),
('المرفأ العذب','أراضي التاج','house_sunglass','house_sunglass',22),
('جزيرة الخالب','أراضي التاج','house_celtigar','house_celtigar',23),
('قلعة هايفورد','أراضي التاج','house_hayford','house_hayford',24),
('قلعة ستوكوورث','أراضي التاج','house_stokeworth','house_stokeworth',25),
('الجدران البيضاء','أراضي الثالوث','house_butterwell','house_butterwell',26),
('السياج الحجري','أراضي الثالوث','house_bracken','house_bracken',27),
('شجرة الغدفان','أراضي الثالوث','house_blackwood','house_blackwood',28),
('ريڤررن','أراضي الثالوث','house_tully','house_tully',29),
('قلعة داري','أراضي الثالوث','house_darry','house_darry',30),
('بهو البلوط','أراضي الثالوث','house_smallwood','house_smallwood',31),
('التوأمتان','أراضي الثالوث','house_frey','house_frey',32),
('سيجارد','أراضي الثالوث','house_mallister','house_mallister',33),
('بركة العذارى','أراضي الثالوث','house_mooton','house_mooton',34),
('هارنهال','أراضي الثالوث','house_whent','house_whent',35),
('الحجر العتيق','أراضي الثالوث','house_mudd','house_mudd',36),
('ستورمز إند','أراضي العاصفة','house_baratheon','house_baratheon',37),
('بهو المساء','أراضي العاصفة','house_tarth','house_tarth',38),
('الجزيرة الخضراء','أراضي العاصفة','house_estermont','house_estermont',39),
('الرقوق','أراضي العاصفة','house_penrose','house_penrose',40),
('المشنقة الرمادية','أراضي العاصفة','house_trant','house_trant',41),
('المرفأ الأسود','أراضي العاصفة','house_dondarrion','house_dondarrion',42),
('ستونلهم','أراضي العاصفة','house_swann','house_swann',43),
('وكر الجرافن','أراضي العاصفة','house_connington','house_connington',44),
('بهو الحصاد','أراضي العاصفة','house_selmy','house_selmy',45),
('عش الغراب','أراضي العاصفة','house_morrigen','house_morrigen',46),
('الغابة المطيرة','أراضي العاصفة','house_seaworth','house_seaworth',47),
('بلاكتايد','جزر الحديد','house_blacktyde','house_blacktyde',48),
('لوردزپورت','جزر الحديد','house_botley','house_botley',49),
('پايك','جزر الحديد','house_greyjoy','house_greyjoy',50),
('هامرهورن','جزر الحديد','house_goodbrother','house_goodbrother',51),
('ويك القديمة','جزر الحديد','house_drumm','house_drumm',52),
('جرف الملح','جزر الحديد','house_sunderly','house_sunderly',53),
('المنارة الوحيدة','جزر الحديد','house_farwynd','house_farwynd',54),
('ڤولمارك','جزر الحديد','house_volmark','house_volmark',55),
('البروج العشرة','جزر الحديد','house_harlaw','house_harlaw',56),
('أوركمونت','جزر الحديد','house_hoare','house_hoare',57),
('هضبة الجحيم','دورن','house_uller','house_uller',58),
('بلاكمونت','دورن','house_blackmont','house_blackmont',59),
('تل الأشباح','دورن','house_toland','house_toland',60),
('غابة الليمون','دورن','house_dalt','house_dalt',61),
('ستارفول','دورن','house_dayne','house_dayne',62),
('قلعة السماء','دورن','house_fowler','house_fowler',63),
('صنسبير','دورن','house_martell','house_martell',64),
('مقبرة الملك','دورن','house_manwoody','house_manwoody',65),
('ويل','دورن','house_wyl','house_wyl',66),
('يورنوود','دورن','house_yronwood','house_yronwood',67),
('وادي القرون','أراضي الغرب','house_brax','house_brax',68),
('بهو تاربك','أراضي الغرب','house_tarbeck','house_tarbeck',69),
('كاستمير','أراضي الغرب','house_reyne','house_reyne',70),
('حقل الذرة','أراضي الغرب','house_swyft','house_swyft',71),
('الجزيرة القصية','أراضي الغرب','house_farman','house_farman',72),
('كراكهول','أراضي الغرب','house_crakehall','house_crakehall',73),
('كاسترلي روك','أراضي الغرب','house_lannister','house_lannister',74),
('الناب الذهبي','أراضي الغرب','house_lefford','house_lefford',75),
('الجرف','أراضي الغرب','house_westerling','house_westerling',76),
('آشمارك','أراضي الغرب','house_marbrand','house_marbrand',77),
('حصن كليجاين','أراضي الغرب','house_clegane','house_clegane',78),
('هايجاردن','منطقة المرعى','house_tyrell','house_tyrell',79),
('أشفورد','منطقة المرعى','house_ashford','house_ashford',80),
('السنديانة القديمة','منطقة المرعى','house_oakheart','house_oakheart',81),
('ستارپيك','منطقة المرعى','house_peake','house_peake',82),
('هورن هيل','منطقة المرعى','house_tarly','house_tarly',83),
('البستان الذهبي','منطقة المرعى','house_rowan','house_rowan',84),
('الكرمة','منطقة المرعى','house_redwyne','house_redwyne',85),
('قلعة المياة الوضاءة','منطقة المرعى','house_florent','house_florent',86),
('البرج العالي','منطقة المرعى','house_hightower','house_hightower',87),
('ربوة العسل','منطقة المرعى','house_beesbury','house_beesbury',88),
('جسر العلقم','منطقة المرعى','house_caswell','house_caswell',89),
('ستاندفاست','منطقة المرعى','house_osgrey','house_osgrey',90),
('كولدموت','منطقة المرعى','house_webber','house_webber',91),
('العش','وادي آرن','house_arryn','house_arryn',92),
('النجوم التسعة','وادي آرن','house_templeton','house_templeton',93),
('الوادي الرمادي','وادي آرن','house_tollett','house_tollett',94),
('بلدة النوارس','وادي آرن','house_grafton','house_grafton',95),
('ردفورت','وادي آرن','house_redfort','house_redfort',96),
('الأخوات الثلاث','وادي آرن','house_sunderland','house_sunderland',97),
('بيت القلوب','وادي آرن','house_corbray','house_corbray',98),
('رونستون','وادي آرن','house_royce','house_royce',99),
('السنديانة الحديدية','وادي آرن','house_waynwood','house_waynwood',100),
('الأصابع','وادي آرن','house_baelish','house_baelish',101)
on conflict (name_ar) do nothing;

-- ثوابت القلاع
create or replace function castle_garrison() returns bigint language sql immutable as $$ select 1500::bigint $$;
create or replace function castle_income() returns bigint language sql immutable as $$ select 245::bigint $$;  -- 5 أقمار

-- قائمة القلاع للعرض
create or replace function castles_list() returns table(
  id int, name_ar text, region text, owner_family text, owner_name text, home_name text,
  holder_id uuid, holder_name text, defense bigint, mine boolean)
language sql security definer stable set search_path = public as $$
  select c.id, c.name_ar, c.region, c.owner_family, fo.name_ar, fh.name_ar, c.holder_id, p.username,
         case when c.holder_id is null then castle_garrison()
              else (round((army_power(c.holder_id)).def * 1.25 / 10.0) * 10)::bigint end,
         c.owner_family = (select family_code from profiles where id = auth.uid())
  from castles c
  left join families fo on fo.code = c.owner_family
  left join families fh on fh.code = c.home_family
  left join profiles p on p.id = c.holder_id
  order by c.sort
$$;
grant execute on function castles_list() to anon, authenticated;

-- تولّي حماية قلعة تملكها عائلتك (أو أخذها من فرد أضعف دفاعاً)
create or replace function claim_castle(p_castle int) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; mydef bigint; hdef bigint;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family is distinct from me.family_code then raise exception 'هذه القلعة ليست لعائلتك'; end if;
  if c.holder_id = me.id then raise exception 'أنت حاميها بالفعل'; end if;
  if exists (select 1 from castles where holder_id = me.id) then raise exception 'أنت تحمي قلعة أخرى، اترك حمايتها أولاً'; end if;
  if c.holder_id is not null then
    select (army_power(me.id)).def into mydef;
    select (army_power(c.holder_id)).def into hdef;
    if mydef <= hdef then raise exception 'حاميها الحالي أقوى منك في الدفاع'; end if;
  end if;
  update castles set holder_id = me.id where id = p_castle;
  insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' أصبحت حامية ' else ' أصبح حامي ' end || c.name_ar, 'castle');
end $$;
grant execute on function claim_castle(int) to authenticated;

create or replace function release_castle() returns void
language sql security definer set search_path = public as $$
  update castles set holder_id = null where holder_id = auth.uid()
$$;
grant execute on function release_castle() to authenticated;

-- تعديل النفوذ بعد المعارك (لا ينزل تحت الصفر)
create or replace function add_influence(p_user uuid, p_delta bigint) returns void
language sql security definer set search_path = public as $$
  update profiles set influence = greatest(0, influence + p_delta) where id = p_user and not is_admin
$$;
revoke execute on function add_influence(uuid, bigint) from public, anon, authenticated;

-- الهجوم على قلعة
create or replace function attack_castle(p_castle int) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; h profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb := '{}'::jsonb; cost constant bigint := 14;
        fam_castles int; owner_name text; defender_label text;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  select count(*) into fam_castles from castles where owner_family = me.family_code;
  if fam_castles >= 2 then raise exception 'عائلتك تملك قلعتين، وهذا هو الحد الأقصى'; end if;
  if exists (select 1 from castles where holder_id = me.id) then raise exception 'أنت تحمي قلعة، ولا يمكنك الاستيلاء على أخرى'; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= 5 then
    raise exception 'وصلت إلى الحد اليومي: 5 هجمات في اليوم';
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف 2 أيل، وخزينتك لا تكفي'; end if;

  select (army_power(me.id)).atk into a;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;
  select name_ar into owner_name from families where code = c.owner_family;

  if c.holder_id is not null then
    select * into h from profiles where id = c.holder_id for update;
    select (army_power(h.id)).def * 1.25 into d;
    defender_label := h.username;
  else
    d := castle_garrison();
    defender_label := 'حرس ' || coalesce(owner_name, c.name_ar);
  end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    al := apply_losses(me.id, 0.15 * ratio);
    if h.id is not null then
      loot := floor(h.treasury_stars * 0.10);
      update profiles set treasury_stars = treasury_stars - loot where id = h.id;
      update profiles set treasury_stars = treasury_stars + loot where id = me.id;
      dl := apply_losses(h.id, 0.15 + 0.15 * ratio);
      perform add_influence(h.id, -1);
    end if;
    update castles set owner_family = me.family_code, holder_id = me.id, captured_at = now() where id = c.id;
    perform add_influence(me.id, 5);
    insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' استولت على ' else ' استولى على ' end
      || c.name_ar || ' من ' || coalesce(owner_name, 'حاميتها'), 'castle');
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    perform add_influence(me.id, -1);
    if h.id is not null then
      dl := apply_losses(h.id, 0.15 * ratio);
      perform add_influence(h.id, 2);
    end if;
    insert into news (body, kind) values (defender_label || ' صدّ هجوم ' || me.username || ' على ' || c.name_ar, 'castle');
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
  values (me.id, h.id, me.username, defender_label || ' (' || c.name_ar || ')', won, round(ar), round(dr), loot, al, dl);

  return json_build_object('won', won, 'loot', loot, 'attack', round(ar), 'defense', round(dr),
                           'attacker_losses', al, 'defender_losses', dl, 'castle', c.name_ar);
end $$;
grant execute on function attack_castle(int) to authenticated;

-- لا نُكرر خبر معارك القلاع في الشريط (له خبره الخاص)
create or replace function news_on_battle() returns trigger
language plpgsql security definer set search_path = public as $$
declare ag text; dg text;
begin
  if new.defender_name like '%(%)' then return new; end if;
  select gender into ag from profiles where id = new.attacker_id;
  select gender into dg from profiles where id = new.defender_id;
  insert into news (body, kind) values (
    case when new.attacker_won
      then new.attacker_name || case when ag = 'f' then ' هاجمت ' else ' هاجم ' end || new.defender_name
           || case when ag = 'f' then ' وانتصرت ' else ' وانتصر ' end || case when dg = 'f' then 'عليها' else 'عليه' end
      else new.defender_name || case when dg = 'f' then ' صدّت' else ' صدّ' end || ' هجوم ' || new.attacker_name end, 'battle');
  return new;
end $$;

-- المعارك بين اللاعبين تمسّ النفوذ: الفائز +2 والخاسر −1
create or replace function battles_influence() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.defender_name like '%(%)' or new.defender_id is null then return new; end if;  -- معارك القلاع تُحسب داخلها
  if new.attacker_won then
    perform add_influence(new.attacker_id, 2); perform add_influence(new.defender_id, -1);
  else
    perform add_influence(new.defender_id, 2); perform add_influence(new.attacker_id, -1);
  end if;
  return new;
end $$;
drop trigger if exists trg_battles_influence on battles;
create trigger trg_battles_influence after insert on battles for each row execute function battles_influence();

-- مكافأة الدخول اليومي + نصيب اللاعب من دخل قلاع عائلته
create or replace function claim_daily() returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; streak int; reward bigint; members int; castles_n int; share bigint := 0;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then return json_build_object('ok', false); end if;
  if me.last_login_bonus is not null and me.last_login_bonus > now() - interval '24 hours' then
    return json_build_object('ok', false, 'next', me.last_login_bonus + interval '24 hours', 'streak', me.login_streak);
  end if;
  if me.last_login_bonus is null or me.last_login_bonus < now() - interval '48 hours' or me.login_streak >= 7 then
    streak := 1;
  else
    streak := me.login_streak + 1;
  end if;
  reward := case when streak = 7 then 98 else 70 end;
  select count(*) into castles_n from castles where owner_family = me.family_code;
  if castles_n > 0 then
    select count(*) into members from profiles where family_code = me.family_code;
    share := floor(castles_n * castle_income() / greatest(members, 1));
  end if;
  update profiles set treasury_stars = treasury_stars + reward + share, login_streak = streak, last_login_bonus = now() where id = me.id;
  return json_build_object('ok', true, 'reward', reward, 'streak', streak, 'castle_share', share, 'castles', castles_n);
end $$;

-- ترتيب العائلات: القلاع ثم قوة جيوش الأفراد
create or replace function family_ranking() returns table(rank int, code text, name_ar text, region text, castles int, members int, power bigint)
language sql security definer stable set search_path = public as $$
  with f as (
    select f.code, f.name_ar, f.region,
           (select count(*)::int from castles c where c.owner_family = f.code) as castles,
           (select count(*)::int from profiles p where p.family_code = f.code) as members,
           coalesce((select sum((army_power(p.id)).atk + (army_power(p.id)).def) from profiles p where p.family_code = f.code), 0)::bigint as power
    from families f
  )
  select (row_number() over (order by castles desc, power desc, name_ar))::int, code, name_ar, region, castles, members,
         (round(power / 100.0) * 100)::bigint
  from f where members > 0
  order by 1
$$;
grant execute on function family_ranking() to anon, authenticated;

-- كل الألقاب والشارات لكل لاعب
create or replace function player_honors() returns table(id uuid, court text, lord text, protector boolean)
language sql security definer stable set search_path = public as $$
  with players as (
    select p.id, p.gender, p.influence, p.created_at, p.family_code, f.region,
           (army_power(p.id)).atk + (army_power(p.id)).def as power
    from profiles p left join families f on f.code = p.family_code where not p.is_admin
  ), court as (
    select id, gender, influence, (row_number() over (order by influence desc, created_at))::int as rk from players
  ), lords as (
    select distinct on (region) id, region from players where power > 0 order by region, power desc, created_at
  ), top_family as (
    select code from family_ranking() where rank = 1 and castles > 0
  )
  select p.id,
         (select case when c.influence > 0 then (select case when p.gender = 'f' then t.title_f else t.title_m end from titles t where t.rank = c.rk) end from court c where c.id = p.id),
         (select case when p.gender = 'f' then 'سيدة ' else 'سيد ' end || l.region from lords l where l.id = p.id),
         p.family_code in (select code from top_family)
  from players p
$$;
grant execute on function player_honors() to anon, authenticated;

-- المايستر يضيف قلعة
create or replace function add_castle(p_name text, p_family text) returns int
language plpgsql security definer set search_path = public as $$
declare f families; nid int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into f from families where code = p_family;
  if not found then raise exception 'اختر عائلة'; end if;
  p_name := trim(p_name);
  if char_length(p_name) < 2 then raise exception 'اكتب اسم القلعة'; end if;
  if exists (select 1 from castles where name_ar = p_name) then raise exception 'القلعة موجودة'; end if;
  insert into castles (name_ar, region, home_family, owner_family, sort)
  values (p_name, f.region, f.code, f.code, coalesce((select max(sort) from castles where region = f.region), 1000))
  returning id into nid;
  return nid;
end $$;
grant execute on function add_castle(text, text) to authenticated;
