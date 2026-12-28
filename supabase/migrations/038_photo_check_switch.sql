-- 038_photo_check_switch.sql — the switch of the animal check works everywhere
-- (Pak D 2026-12-28: a clear photo of a dressed-up poodle was refused, "kalau
-- gak hilangkan dulu restriction tersebut"). Run once AFTER 028. Re-runnable.
--
-- * post_photo_check = 0 now also makes the Edge Function answer "passes". The
--   app removes a photo as soon as the function refuses it, so until now the
--   lowest score had to be set to 0 as well.
-- * The lowest score goes with the new model of the same release
--   (docs/ANIMAL_CHECK.md). This does not turn the check on or off.
begin;

update private.settings set value = 0.6
 where key = 'post_photo_min_score' and value = 0;

create or replace function public.admin_record_post_photo(p_name text, p_object uuid, p_score numeric)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare ok boolean := private.setting('post_photo_check') = 0
                   or p_score >= private.setting('post_photo_min_score');
begin
  insert into private.post_photo_checks(object_id, score, has_animal) values (p_object, p_score, ok)
  on conflict (object_id) do update set score = excluded.score, has_animal = excluded.has_animal, checked_at = now();
  -- Verdicts are needed only between the upload and the post.
  delete from private.post_photo_checks c where c.checked_at < now() - interval '30 days';
  if private.post_object_id(p_name) = p_object then
    if ok then
      update public.pet_posts p set hidden_at = null, hidden_reason = null
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    else
      update public.pet_posts p set hidden_reason = 'no_animal'
       where p.media_path = p_name and p.hidden_reason = 'photo_check';
    end if;
  end if;
  return ok;
end $$;

commit;
