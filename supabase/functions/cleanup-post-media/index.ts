// cleanup-post-media — deletes files in the private "pet-posts" bucket that
// belong to no post and are older than one day (upload cancelled, delete that
// failed, user who never came back). Added in 0.6.2 (QA 2026-12-12).
// Since 0.6.5 it also cleans the private "flash" bucket: Flash photos past the
// owner's archive period (rows are deleted by admin_flash_cleanup) and files
// that belong to no Flash. Since 040 also the "community-media" bucket,
// since 044 also "lost-pets".
//
// Supabase does not allow deleting storage files from SQL, so this runs with
// the service role through the Storage API. It only deletes paths returned by
// public.admin_orphan_post_media (callable by the service role only).
//
// Deploy once:   supabase functions deploy cleanup-post-media --no-verify-jwt
// Secret:        supabase secrets set CLEANUP_TOKEN=<random 32+ chars>
// Schedule:      Dashboard > Integrations > Cron > new job, daily 03:30,
//                "Supabase Edge Function" cleanup-post-media, POST, header
//                x-cleanup-token: <same token>
// (SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.)
import { createClient } from "jsr:@supabase/supabase-js@2";

Deno.serve(async (req) => {
  const token = Deno.env.get("CLEANUP_TOKEN") ?? "";
  if (req.method !== "POST" || token.length < 32 || req.headers.get("x-cleanup-token") !== token) {
    return new Response(JSON.stringify({ error: "forbidden" }), { status: 403 });
  }
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  let deleted = 0;
  for (let round = 0; round < 10; round++) {
    const { data, error } = await db.rpc("admin_orphan_post_media", { lim: 500 });
    if (error) return new Response(JSON.stringify({ error: error.message, deleted }), { status: 500 });
    const paths = (data as string[] | null) ?? [];
    if (paths.length === 0) break;
    for (let i = 0; i < paths.length; i += 100) {
      const { error: e } = await db.storage.from("pet-posts").remove(paths.slice(i, i + 100));
      if (e) return new Response(JSON.stringify({ error: e.message, deleted }), { status: 500 });
      deleted += Math.min(100, paths.length - i);
    }
  }
  // Flash (0.6.5). The function deletes expired rows and returns their paths
  // plus leftovers; a path whose removal fails comes back as a leftover.
  let flashDeleted = 0;
  for (let round = 0; round < 10; round++) {
    const { data, error } = await db.rpc("admin_flash_cleanup", { lim: 500 });
    if (error) {
      // Migration 018 not run yet: keep the pet-posts result.
      if (/admin_flash_cleanup/.test(error.message)) break;
      return new Response(JSON.stringify({ error: error.message, deleted, flashDeleted }), { status: 500 });
    }
    const paths = (data as string[] | null) ?? [];
    if (paths.length === 0) break;
    for (let i = 0; i < paths.length; i += 100) {
      const { error: e } = await db.storage.from("flash").remove(paths.slice(i, i + 100));
      if (e) return new Response(JSON.stringify({ error: e.message, deleted, flashDeleted }), { status: 500 });
      flashDeleted += Math.min(100, paths.length - i);
    }
  }
  // Photos and videos in communities (migration 040): files of no message.
  let communityDeleted = 0;
  for (let round = 0; round < 10; round++) {
    const { data, error } = await db.rpc("admin_orphan_community_media", { lim: 500 });
    if (error) {
      // Migration 040 not run yet: keep the results above.
      if (/admin_orphan_community_media/.test(error.message)) break;
      return new Response(JSON.stringify({ error: error.message, deleted, flashDeleted, communityDeleted }), { status: 500 });
    }
    const paths = (data as string[] | null) ?? [];
    if (paths.length === 0) break;
    for (let i = 0; i < paths.length; i += 100) {
      const { error: e } = await db.storage.from("community-media").remove(paths.slice(i, i + 100));
      if (e) return new Response(JSON.stringify({ error: e.message, deleted, flashDeleted, communityDeleted }), { status: 500 });
      communityDeleted += Math.min(100, paths.length - i);
    }
  }
  // Photos of lost-pet announcements and their chats (migration 044).
  let lostDeleted = 0;
  for (let round = 0; round < 10; round++) {
    const { data, error } = await db.rpc("admin_orphan_lost_media", { lim: 500 });
    if (error) {
      // Migration 044 not run yet: keep the results above.
      if (/admin_orphan_lost_media/.test(error.message)) break;
      return new Response(JSON.stringify({ error: error.message, deleted, flashDeleted, communityDeleted, lostDeleted }), { status: 500 });
    }
    const paths = (data as string[] | null) ?? [];
    if (paths.length === 0) break;
    for (let i = 0; i < paths.length; i += 100) {
      const { error: e } = await db.storage.from("lost-pets").remove(paths.slice(i, i + 100));
      if (e) return new Response(JSON.stringify({ error: e.message, deleted, flashDeleted, communityDeleted, lostDeleted }), { status: 500 });
      lostDeleted += Math.min(100, paths.length - i);
    }
  }
  return new Response(JSON.stringify({ deleted, flashDeleted, communityDeleted, lostDeleted }), { headers: { "content-type": "application/json" } });
});
