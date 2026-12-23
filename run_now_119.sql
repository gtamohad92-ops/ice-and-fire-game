-- الأسر: الكسور تُحسب بالحظ، فمن خسر 3 جنود قد يُؤسر منهم واحد
-- الأسر بعد كل معركة بين لاعبين
create or replace function battles_capture() returns trigger language plpgsql security definer set search_path = public as $$
declare win uuid; los uuid; loss jsonb; u jsonb := '{}'; e record; q int; tot int := 0; val bigint := 0; room int; c captures; pa profiles; pb profiles; nb int; fr numeric;
begin
  if gs('prison_on') <> 1 or new.attacker_id is null or new.defender_id is null then return new; end if;
  select * into pa from profiles where id = new.attacker_id; select * into pb from profiles where id = new.defender_id;
  if pa.is_admin or pb.is_admin or (pa.family_code is not null and pa.family_code = pb.family_code) then return new; end if;
  select count(*) into nb from battles where created_at > now() - interval '1 day' and ((attacker_id = new.attacker_id and defender_id = new.defender_id) or (attacker_id = new.defender_id and defender_id = new.attacker_id));
  if nb > gs('prison_pair_max') then return new; end if;
  if new.attacker_won then win := new.attacker_id; los := new.defender_id; loss := new.defender_losses;
  else win := new.defender_id; los := new.attacker_id; loss := new.attacker_losses; end if;
  room := gs('prison_cap')::int - coalesce((select sum(n) from captures where captor = win and status = 'held'), 0);
  if room <= 0 or loss is null then return new; end if;
  for e in select l.key, l.value::int v, un.price_stars p from jsonb_each_text(loss) l join units un on un.code = l.key
      where l.key not in ('spies', 'watchmen', 'siege', 'dragon') order by un.price_stars desc loop
    fr := e.v * gs('prison_pct') / 100;
    q := least(floor(fr)::int + case when random() < fr - floor(fr) then 1 else 0 end, room - tot);
    if q > 0 then u := u || jsonb_build_object(e.key, q); tot := tot + q; val := val + q * e.p; end if;
    exit when tot >= room;
  end loop;
  if tot = 0 then return new; end if;
  insert into captures (captor, owner, battle_id, units, n, value, ransom, deadline, decide_until)
    values (win, los, new.id, u, tot, val, greatest(1, floor(val * gs('prison_ransom_pct') / 100)),
      now() + make_interval(hours => gs('prison_hours')::int), now() + make_interval(hours => (gs('prison_hours') + gs('prison_decide_hours'))::int))
    returning * into c;
  perform cap_letter(los, 'taken', c, win, 'وقع بعض رجالك في الأسر بعد معركتك أمام ' || (select username from profiles where id = win) ||
    '. فديتهم ' || c.ransom || ' نجمة. إن لم تُدفع خلال ' || gs('prison_hours')::int || ' ساعة، صار أمرهم بيد آسرهم.');
  perform cap_letter(win, 'held', c, los, 'أسرت ' || c.n || ' من رجال ' || (select username from profiles where id = los) ||
    ' بعد المعركة، وهم الآن في سجنك. فإن دفع فديتهم (' || c.ransom || ' نجمة) صارت لك وعادوا إليه.');
  return new;
end $$;
drop trigger if exists trg_battles_capture on battles;
create trigger trg_battles_capture after insert on battles for each row execute function battles_capture();
select 'تم' as "الأسر";
