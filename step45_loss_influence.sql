-- ===== الخسائر تُنقص النفوذ (والأرقام قابلة للتعديل من قواعد اللعبة) =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('inf_battle_win', 2, 'نفوذ الانتصار في معركة', 'war', 6, 0, 1000),
 ('inf_battle_loss', 3, 'نفوذ يُخصم عند الهزيمة في معركة', 'war', 7, 0, 1000),
 ('inf_castle_take', 5, 'نفوذ الاستيلاء على قلعة', 'war', 8, 0, 1000),
 ('inf_castle_fail', 3, 'نفوذ يُخصم عند الفشل في الهجوم على قلعة', 'war', 9, 0, 1000),
 ('inf_castle_lost', 5, 'نفوذ يُخصم من سيد القلعة حين تسقط', 'war', 10, 0, 1000),
 ('inf_castle_hold', 2, 'نفوذ سيد القلعة حين يصدّ هجوماً', 'war', 11, 0, 1000),
 ('inf_threat_loss', 5, 'نفوذ يُخصم حين تنجح غارة التهديد', 'threats', 6, 0, 1000)
on conflict (key) do nothing;

CREATE OR REPLACE FUNCTION public.battles_influence()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.defender_name like '%(%)' or new.defender_id is null then return new; end if;  -- معارك القلاع تُحسب داخلها
  if new.attacker_won then
    perform add_influence(new.attacker_id, gs('inf_battle_win')::bigint); perform add_influence(new.defender_id, -gs('inf_battle_loss')::bigint);
  else
    perform add_influence(new.defender_id, gs('inf_battle_win')::bigint); perform add_influence(new.attacker_id, -gs('inf_battle_loss')::bigint);
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.attack_castle_core(p_castle integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; h profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb := '{}'::jsonb; cost bigint := gs('attack_cost');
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
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= gs('attacks_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % هجمات في اليوم', gs('attacks_per_day')::int;
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;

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
      loot := floor(h.treasury_stars * gs('loot_pct') / 100);
      update profiles set treasury_stars = treasury_stars - loot where id = h.id;
      update profiles set treasury_stars = treasury_stars + loot where id = me.id;
      dl := apply_losses(h.id, 0.15 + 0.15 * ratio);
      perform add_influence(h.id, -gs('inf_castle_lost')::bigint);
    end if;
    update castles set owner_family = me.family_code, holder_id = me.id, captured_at = now() where id = c.id;
    perform add_influence(me.id, gs('inf_castle_take')::bigint);
    insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' استولت على ' else ' استولى على ' end
      || c.name_ar || ' من ' || coalesce(owner_name, 'حاميتها'), 'castle');
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    perform add_influence(me.id, -gs('inf_castle_fail')::bigint);
    if h.id is not null then
      dl := apply_losses(h.id, 0.15 * ratio);
      perform add_influence(h.id, gs('inf_castle_hold')::bigint);
    end if;
    insert into news (body, kind) values (defender_label || ' صدّ هجوم ' || me.username || ' على ' || c.name_ar, 'castle');
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
  values (me.id, h.id, me.username, defender_label || ' (' || c.name_ar || ')', won, round(ar), round(dr), loot, al, dl);

  return json_build_object('won', won, 'loot', loot, 'attack', round(ar), 'defense', round(dr),
                           'attacker_losses', al, 'defender_losses', dl, 'castle', c.name_ar);
end $function$;

CREATE OR REPLACE FUNCTION public.resolve_threats()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t threats; c record; s int; d bigint; pct int; r player_resources; l jsonb;
begin
  for t in select * from threats where status = 'warned' and strikes_at <= now() order by id for update skip locked loop
    for c in select cs.id, cs.name_ar, cs.holder_id from castles cs join profiles p on p.id = cs.holder_id
             where cs.region = t.region and not p.is_admin loop
      s := gs('threat_min')::int + floor(random() * (gs('threat_max') - gs('threat_min') + 1))::int;
      d := castle_defense(c.id);
      if d >= s then
        update profiles set influence = influence + gs('threat_influence') where id = c.holder_id;
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, true);
      else
        pct := least(10, greatest(3, round(3 + 7 * (s - d)::numeric / s)))::int;
        select * into r from player_resources where user_id = c.holder_id for update;
        l := json_build_object('pct', pct,
          'wood', floor(coalesce(r.wood, 0) * pct / 100.0), 'iron', floor(coalesce(r.iron, 0) * pct / 100.0),
          'grain', floor(coalesce(r.grain, 0) * pct / 100.0), 'horses', floor(coalesce(r.horses, 0) * pct / 100.0))::jsonb;
        if r.user_id is not null then
          update player_resources set wood = wood - (l->>'wood')::int, iron = iron - (l->>'iron')::int,
            grain = grain - (l->>'grain')::int, horses = horses - (l->>'horses')::int where user_id = c.holder_id;
        end if;
        perform add_influence(c.holder_id, -gs('inf_threat_loss')::bigint);
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled, loss)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, false, l);
      end if;
    end loop;
    update threats set status = 'done', resolved_at = now() where id = t.id;
  end loop;
end $function$;

select 'تم' as "الخسائر والنفوذ";
