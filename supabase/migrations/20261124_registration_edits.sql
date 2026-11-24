-- 管理員編輯學員資料＋編輯紀錄
-- 1. 管理員（後台登入）可修改報名者的基本資料欄位（仍受資料表原有的格式檢查限制）。
-- 2. 每次由管理員修改，會自動記下「誰、什麼時候、改了哪些欄位（改前→改後）」，其他管理員可在後台查看。
-- 3. 改成與其他報名重複的 Email 或電話時拒絕（DUPLICATE_REGISTRATION）。
-- 系統排程、報名者補件頁（服務帳號）造成的變更不記錄為管理員編輯。

alter table public.registrations
  add column if not exists edited_at timestamptz,
  add column if not exists edited_by text;

create table if not exists public.registration_edits (
  id bigint generated always as identity primary key,
  registration_id uuid not null,              -- 不設外鍵：報名移到垃圾桶再還原時，紀錄仍保留
  edited_at timestamptz not null default now(),
  editor text not null,                       -- 編輯的管理員 Email
  changes jsonb not null                      -- [{ "field": 欄位, "old": 改前, "new": 改後 }]
);
create index if not exists registration_edits_reg_idx on public.registration_edits (registration_id, edited_at desc);
alter table public.registration_edits enable row level security;
revoke all on public.registration_edits from anon, authenticated;
grant select on public.registration_edits to authenticated;
drop policy if exists "admins read registration edits" on public.registration_edits;
create policy "admins read registration edits" on public.registration_edits
  for select to authenticated using ((select private.is_admin()));

-- 管理員可修改的欄位（RLS 仍限定只有管理員能更新）
grant update (batch, name, birth_date, email, phone, line, school, dept, grad_date,
              military, work_exp, motivation, ai_exp, note)
  on public.registrations to authenticated;

create or replace function private.log_registration_edit()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare
  editor text := nullif(lower(coalesce(auth.jwt() ->> 'email', '')), '');
  f text;
  o jsonb := to_jsonb(old);
  n jsonb := to_jsonb(new);
  diff jsonb := '[]'::jsonb;
begin
  -- 只記錄已登入使用者（管理員）造成的變更
  if editor is null then return new; end if;

  if (lower(new.email) is distinct from lower(old.email) or new.phone is distinct from old.phone)
     and exists (select 1 from public.registrations r
                 where r.id <> new.id and (lower(r.email) = lower(new.email) or r.phone = new.phone)) then
    raise exception 'DUPLICATE_REGISTRATION' using errcode = 'P0001';
  end if;

  foreach f in array array['batch','name','birth_date','email','phone','line','school','dept','grad_date',
                           'military','work_exp','motivation','ai_exp','note'] loop
    if (o -> f) is distinct from (n -> f) then
      diff := diff || jsonb_build_array(jsonb_build_object('field', f, 'old', o -> f, 'new', n -> f));
    end if;
  end loop;

  if jsonb_array_length(diff) > 0 then
    new.edited_at := now();
    new.edited_by := editor;
    insert into public.registration_edits (registration_id, editor, changes) values (new.id, editor, diff);
  end if;
  return new;
end;
$$;
revoke all on function private.log_registration_edit() from public, anon, authenticated;

drop trigger if exists registrations_log_edit on public.registrations;
create trigger registrations_log_edit
  before update on public.registrations
  for each row execute function private.log_registration_edit();
