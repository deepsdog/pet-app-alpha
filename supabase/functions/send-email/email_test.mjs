// node --experimental-strip-types --test supabase/functions/send-email/email_test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { buildEmail } from "./email.ts";

const sender = {
  api_key: "k", sender: "Kumpaw <notifikasi@kumpaw.id>", reply_to: "a@example.com",
  web_url: "https://kumpaw.id", functions_url: "https://x.supabase.co/functions/v1",
};
const job = (items, locale = "id") => ({
  email: "ani@example.com", locale, display_name: "Ani", code: "11111111-1111-1111-1111-111111111111", ids: [1], items,
});

test("summary in the chosen language, with a way to stop", () => {
  const items = [
    { kind: "friend_post", actor: "Budi", events: 1, pet: undefined },
    { kind: "community_post", actor: "Budi", community: "Pecinta Kucing", events: 3 },
  ];
  const id = buildEmail(job(items), sender);
  assert.equal(id.subject, "Ringkasan kabar Kumpaw hari ini");
  assert.match(id.text, /3 pesan baru di komunitas Pecinta Kucing/);
  assert.match(id.html, /berhenti-email\.html\?c=11111111/);
  assert.equal(id.headers["List-Unsubscribe"],
    "<https://x.supabase.co/functions/v1/send-email?unsubscribe=11111111-1111-1111-1111-111111111111>");
  assert.match(buildEmail(job(items, "en"), sender).text, /3 new messages in Pecinta Kucing/);
});

test("a lost pet is the subject, on one line", () => {
  const m = buildEmail(job([{ kind: "lost_pet", actor: "Budi", events: 1, pet: "Milo\nBcc: x", area: "Tebet" }]), sender);
  assert.equal(m.subject, "Pet hilang: Milo Bcc: x, terakhir terlihat di sekitar Tebet (diumumkan Budi)");
});

test("names cannot add HTML", () => {
  const m = buildEmail(job([{ kind: "friend_post", actor: '<img src="x">', events: 1 }]), sender);
  assert.ok(!m.html.includes("<img"));
});

test("long lists are cut", () => {
  const m = buildEmail(job(Array.from({ length: 25 }, () => ({ kind: "friend_post", actor: "B", events: 1 }))), sender);
  assert.match(m.text, /dan 5 kabar lainnya/);
});
