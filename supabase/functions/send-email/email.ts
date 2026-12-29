// Texts of the notification emails (no network, no secrets), so they can be
// tested on their own. Names and the kind of event only, for a lost pet also
// its name and area: never captions, messages, comments or sighting notes.
export type Item = {
  kind:
    | "friend_post" | "community_post" | "community_announcement" | "community_event"
    | "lost_pet" | "sighting" | "lost_chat" | "friend_request" | "friend_accepted";
  actor: string;
  community?: string;
  events: number;
  pet?: string;
  area?: string;
};
export type EmailJob = {
  email: string;
  locale: "id" | "en";
  display_name: string;
  code: string;
  ids: number[];
  items: Item[];
};
export type Sender = {
  api_key: string;
  sender: string;
  reply_to: string | null;
  web_url: string;
  functions_url: string;
};

const esc = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

const MAX_ITEMS = 20;

function line(i: Item, en: boolean): string {
  const a = i.actor, c = i.community ?? "", p = i.pet ?? "";
  switch (i.kind) {
    case "friend_post":
      return en ? `${a} shared a new pet post` : `${a} mengunggah kabar anabul baru`;
    case "community_post":
      return en
        ? `${i.events} new ${i.events === 1 ? "message" : "messages"} in ${c}`
        : `${i.events} pesan baru di komunitas ${c}`;
    case "community_announcement":
      return en ? `New announcement in ${c} from ${a}` : `Pengumuman baru di komunitas ${c} dari ${a}`;
    case "community_event":
      return en ? `Meet-up news in ${c} from ${a}` : `Kabar acara di komunitas ${c} dari ${a}`;
    case "lost_pet":
      return en
        ? `Lost pet: ${p}, last seen around ${i.area ?? "-"} (posted by ${a})`
        : `Pet hilang: ${p}, terakhir terlihat di sekitar ${i.area ?? "-"} (diumumkan ${a})`;
    case "sighting":
      return en ? `${a} reported seeing ${p}` : `${a} melaporkan melihat ${p}`;
    case "lost_chat":
      return en
        ? `${i.events} new ${i.events === 1 ? "message" : "messages"} in the chat about ${p}`
        : `${i.events} pesan baru di chat pengumuman ${p}`;
    case "friend_request":
      return en ? `${a} wants to be your friend` : `${a} ingin berteman dengan Anda`;
    case "friend_accepted":
      return en ? `${a} accepted your friend request` : `${a} menerima permintaan pertemanan Anda`;
  }
}

export function buildEmail(job: EmailJob, s: Sender) {
  const en = job.locale === "en";
  const lines = job.items.map((i) => line(i, en));
  const urgent = job.items.find((i) => i.kind === "sighting" || i.kind === "lost_pet" || i.kind === "lost_chat");
  // Header values must stay on one line.
  const subject = (urgent
    ? line(urgent, en)
    : en ? "Your Kumpaw summary for today" : "Ringkasan kabar Kumpaw hari ini").replace(/\s+/g, " ").slice(0, 150);
  const shown = lines.slice(0, MAX_ITEMS);
  const rest = lines.length - shown.length;
  if (rest > 0) shown.push(en ? `and ${rest} more` : `dan ${rest} kabar lainnya`);

  const hello = en ? `Hello ${job.display_name},` : `Halo ${job.display_name},`;
  const open = en ? "Open Kumpaw" : "Buka Kumpaw";
  const why = en
    ? "You receive this email because you chose Email in Kumpaw > Notifications."
    : "Anda menerima email ini karena memilih Email di Kumpaw > Notifikasi.";
  const stop = en ? "Stop these emails" : "Berhenti menerima email ini";
  const stopUrl = `${s.web_url}/berhenti-email.html?c=${job.code}${en ? "&l=en" : ""}`;

  const html = `<!doctype html><html lang="${en ? "en" : "id"}"><body style="margin:0;background:#FFF8EC;font-family:Arial,sans-serif;color:#3B2A20">` +
    `<div style="max-width:520px;margin:0 auto;padding:24px">` +
    `<p style="font-size:20px;font-weight:bold;margin:0 0 16px">Kumpaw</p>` +
    `<div style="background:#fff;border-radius:16px;padding:20px"><p style="margin:0 0 12px">${esc(hello)}</p>` +
    `<ul style="margin:0 0 20px;padding-left:20px;line-height:1.6">${shown.map((l) => `<li>${esc(l)}</li>`).join("")}</ul>` +
    `<a href="${esc(s.web_url)}" style="display:inline-block;background:#FCC526;color:#3B2A20;font-weight:bold;text-decoration:none;border-radius:24px;padding:12px 22px">${open}</a></div>` +
    `<p style="font-size:12px;line-height:1.5;margin:16px 4px">${why}<br><a href="${esc(stopUrl)}" style="color:#7A5A44">${stop}</a></p>` +
    `</div></body></html>`;
  const text = [hello, "", ...shown.map((l) => `- ${l}`), "", `${open}: ${s.web_url}`, "", why, `${stop}: ${stopUrl}`].join("\n");

  return {
    from: s.sender,
    to: [job.email],
    ...(s.reply_to ? { reply_to: s.reply_to } : {}),
    subject,
    html,
    text,
    headers: {
      "List-Unsubscribe": `<${s.functions_url}/send-email?unsubscribe=${job.code}>`,
      "List-Unsubscribe-Post": "List-Unsubscribe=One-Click",
    },
  };
}
