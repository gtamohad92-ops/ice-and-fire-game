-- المجلس المصغر لا يتحدّث: فحص وإصلاح
-- 1) إن تعطّلت خطوة واحدة في الأحداث التلقائية كانت تُلغي كل الخطوات معها (ومنها تحديث المجلس).
--    الآن تعمل كل خطوة وحدها، ويُسجَّل أي خطأ في جدول auto_event_errors.
create table if not exists auto_event_errors (id bigserial primary key, at timestamptz not null default now(), step text, err text);
alter table auto_event_errors enable row level security;

do $$ declare src text; out text := ''; ln text;
begin
  src := pg_get_functiondef('auto_events'::regproc);
  if position('auto_event_errors' in src) = 0 then
    foreach ln in array regexp_split_to_array(src, E'\n') loop
      if ln ~ '^\s*perform\s+\w+\(.*\);\s*$' then
        ln := regexp_replace(ln, '^(\s*)perform\s+(\w+)(\(.*\));\s*$',
          '\1begin perform \2\3; exception when others then insert into auto_event_errors (step, err) values (''\2'', sqlerrm); end;');
      elsif ln ~ 'then\s+perform\s+\w+\(.*\);\s*end if;\s*$' then
        ln := regexp_replace(ln, 'then\s+perform\s+(\w+)(\(.*\));\s*end if;\s*$',
          'then begin perform \1\2; exception when others then insert into auto_event_errors (step, err) values (''\1'', sqlerrm); end; end if;');
      end if;
      out := out || ln || E'\n';
    end loop;
    execute out;
  end if;
end $$;

create or replace function admin_auto_errors() returns table (at timestamptz, step text, err text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select e.at, e.step, e.err from auto_event_errors e order by e.id desc limit 50;
end $$;
grant execute on function admin_auto_errors() to authenticated;

-- 2) تحديث المجلس الآن، وعرض النتيجة
create temp table _chk (step text, result text);
do $$ begin
  begin perform crown_court(true); insert into _chk values ('تحديث المجلس المصغر وسادة الممالك والعائلات', 'تم بنجاح');
  exception when others then insert into _chk values ('تحديث المجلس المصغر وسادة الممالك والعائلات', 'خطأ: ' || sqlerrm); end;
  begin perform resolve_campaigns(); insert into _chk values ('الحملات', 'تعمل');
  exception when others then insert into _chk values ('الحملات', 'خطأ: ' || sqlerrm); end;
  begin perform resolve_decrees(); insert into _chk values ('المراسيم', 'تعمل');
  exception when others then insert into _chk values ('المراسيم', 'خطأ: ' || sqlerrm); end;
  begin perform resolve_threats(); insert into _chk values ('التهديدات', 'تعمل');
  exception when others then insert into _chk values ('التهديدات', 'خطأ: ' || sqlerrm); end;
  begin perform resolve_watch_call(); insert into _chk values ('حرس الليل', 'تعمل');
  exception when others then insert into _chk values ('حرس الليل', 'خطأ: ' || sqlerrm); end;
  begin perform resolve_tourney(); insert into _chk values ('البطولة', 'تعمل');
  exception when others then insert into _chk values ('البطولة', 'خطأ: ' || sqlerrm); end;
  begin perform resolve_captures(); insert into _chk values ('الأسرى', 'تعمل');
  exception when others then insert into _chk values ('الأسرى', 'خطأ: ' || sqlerrm); end;
end $$;
select step as "الخطوة", result as "النتيجة" from _chk
union all select 'آخر تحديث للمجلس', to_char(crowned_at at time zone 'Asia/Muscat', 'YYYY-MM-DD HH24:MI') from court_meta where k = 1;
