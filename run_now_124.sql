-- رسالة لمن يعيّنه المايستر حامياً لقلعة، ولمن تُسحب منه
create or replace function castles_admin_letter() returns trigger language plpgsql security definer set search_path = public as $$
declare n profiles; o profiles;
begin
  if not is_admin() or new.holder_id is not distinct from old.holder_id then return new; end if;
  if new.holder_id is not null then
    select * into n from profiles where id = new.holder_id;
    perform maester_letter(n.id, 'عيّنك المايستر الأكبر ' || case when n.gender = 'f' then 'حاميةً' else 'حامياً' end || ' لقلعة ' || new.name_ar ||
      ' في ' || coalesce(new.region, 'الممالك') || '، فصرت تحمل لقب «' || case when n.gender = 'f' then 'حامية ' else 'حامي ' end || new.name_ar ||
      '». والقلعة الآن أمانة بين يديك، فاحمها بجيشك.');
    insert into news (body, kind) values ('عيّن المايستر الأكبر ' || n.username || ' ' || case when n.gender = 'f' then 'حاميةً' else 'حامياً' end || ' لقلعة ' || new.name_ar, 'maester');
  end if;
  if old.holder_id is not null then
    select * into o from profiles where id = old.holder_id;
    perform maester_letter(o.id, case when new.holder_id is not null
      then 'نقل المايستر الأكبر حماية قلعة ' || new.name_ar || ' إلى ' || n.username || '.'
      else 'رفع المايستر الأكبر عنك حماية قلعة ' || new.name_ar || '.' end);
  end if;
  return new;
end $$;
drop trigger if exists trg_castles_admin_letter on castles;
create trigger trg_castles_admin_letter after update of holder_id on castles for each row execute function castles_admin_letter();
select 'تم' as "رسائل تعيين الحماة";
