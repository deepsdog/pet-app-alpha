// check-post-photo — does a photo uploaded for the tab Anabul show an animal?
// (Pak D 2026-12-26; migration 028, docs/ANIMAL_CHECK.md)
//
// POST {"path": "<uid>/p/<file>.jpg"} with the user's session: checks that
//   photo, stores the verdict and answers {"animal": true|false}. Only the
//   user's own files.
// GET: runs the model once on a built-in test picture, so a deploy can see that
//   it works on the server ({"ok": true, "ms": ...}; at most once per instance).
// POST {} without a session: checks a few posts that are still waiting for a
//   check (older app versions, or the check was unreachable) and answers how
//   many. It takes no input and reveals nothing, so it needs no token.
//
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided automatically.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { animalScore, selfTest } from "./vision.ts";

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
  "access-control-allow-methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "content-type": "application/json" },
  });

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

/** The stored verdict, or a new check. Null when the file does not exist. */
async function check(path: string): Promise<boolean | null> {
  const { data: rows, error } = await db.rpc("admin_post_photo", { p_name: path });
  if (error) throw new Error(error.message);
  const file = (rows as { object_id: string; has_animal: boolean | null }[])[0];
  if (!file) return null;
  if (file.has_animal !== null) return file.has_animal;
  const { data: blob, error: e } = await db.storage.from("pet-posts").download(path);
  if (e) throw new Error(e.message);
  const score = await animalScore(new Uint8Array(await blob.arrayBuffer()));
  const { data: ok, error: e2 } = await db.rpc("admin_record_post_photo", {
    p_name: path,
    p_object: file.object_id,
    p_score: score,
  });
  if (e2) throw new Error(e2.message);
  return ok === true;
}

let tested: Promise<number> | null = null;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method === "GET") {
    try {
      return json({ ok: true, ms: await (tested ??= selfTest()) });
    } catch (e) {
      tested = null;
      console.error("self test", (e as Error).message);
      return json({ ok: false }, 500);
    }
  }
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  const path = (await req.json().catch(() => null))?.path;
  try {
    if (path === undefined) {
      const { data, error } = await db.rpc("admin_pending_post_photos", { lim: 3 });
      if (error) throw new Error(error.message);
      let checked = 0;
      for (const p of (data as string[] | null) ?? []) {
        try {
          await check(p);
          checked++;
        } catch (e) {
          console.error("pending photo", (e as Error).message);
        }
      }
      return json({ checked });
    }
    const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
    const { data: { user } } = await db.auth.getUser(token);
    if (!user) return json({ error: "unauthorized" }, 401);
    if (typeof path !== "string" || !path.startsWith(`${user.id}/p/`)) return json({ error: "forbidden" }, 403);
    const animal = await check(path);
    return animal === null ? json({ error: "not found" }, 404) : json({ animal });
  } catch (e) {
    console.error((e as Error).message);
    return json({ error: "check failed" }, 500);
  }
});
