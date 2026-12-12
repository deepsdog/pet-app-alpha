// cleanup-post-media — deletes files in the private "pet-posts" bucket that
// belong to no post and are older than one day (upload cancelled, delete that
// failed, user who never came back). Added in 0.6.2 (QA 2026-12-12).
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
  return new Response(JSON.stringify({ deleted }), { headers: { "content-type": "application/json" } });
});
