-- 管理員代學員上傳資料：記下是哪位管理員上傳的（學員自己上傳為 null）
-- 上傳由 reg-upload 函式（服務帳號）寫入，前台／後台都不能直接改這個欄位
alter table public.reg_documents add column if not exists uploaded_by text;
