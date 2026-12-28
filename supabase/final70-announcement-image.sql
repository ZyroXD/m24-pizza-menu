-- final70: compressed deal poster saved with owner announcement draft.
-- Drafts stay owner-only by existing RLS (public read is is_active only).
alter table public.announcements
 add column if not exists image_data text,
 add column if not exists image_name text,
 add column if not exists image_mime text;
alter table public.announcements drop constraint if exists announcements_image_data_len;
alter table public.announcements add constraint announcements_image_data_len
 check (image_data is null or char_length(image_data) <= 700000);
alter table public.announcements drop constraint if exists announcements_image_mime_ok;
alter table public.announcements add constraint announcements_image_mime_ok
 check (image_mime is null or image_mime = 'image/jpeg');
select 'final70 ready' as status,
 (select count(*) from public.announcements where image_data is not null) as drafts_with_poster;
