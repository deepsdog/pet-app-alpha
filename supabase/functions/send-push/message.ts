// Notification texts and FCM payloads (no network, no secrets), so they can be
// tested on their own. The text names the sender and the event only: message
// text, comments and notes are never part of a notification.
export type Job = {
  id: number;
  device_id: string;
  platform: "android" | "ios";
  locale: "id" | "en";
  kind: "message" | "friend_request" | "friend_accepted" | "flash" | "comment" | "sighting" | "lost_chat"
    | "friend_post" | "community_post" | "community_announcement" | "community_event" | "lost_pet";
  actor_id: string;
  actor_name: string;
  ref: string | null;
  community_id: string | null;
  community_name: string | null;
};

// Must match the channel created in scripts/bootstrap.sh (MainActivity).
export const ANDROID_CHANNEL = "kumpaw_umum";

const TEXT: Record<Job["kind"], Record<Job["locale"], string>> = {
  message: { id: "Mengirim pesan baru", en: "Sent you a new message" },
  friend_request: { id: "Ingin berteman dengan Anda", en: "Wants to be your friend" },
  friend_accepted: { id: "Menerima permintaan pertemanan Anda", en: "Accepted your friend request" },
  flash: { id: "Mengirim Flash baru", en: "Sent a new Flash" },
  comment: { id: "Mengomentari unggahan anabul Anda", en: "Commented on your pet post" },
  sighting: { id: "Melaporkan melihat hewan Anda yang hilang", en: "Reported seeing your lost pet" },
  lost_chat: { id: "Menulis di chat pengumuman pet hilang", en: "Wrote in a lost-pet chat" },
  friend_post: { id: "Mengunggah kabar anabul baru", en: "Shared a new pet post" },
  community_post: { id: "Ada pesan baru di komunitas", en: "New messages in the community" },
  community_announcement: { id: "Pengumuman baru di komunitas", en: "New announcement in the community" },
  community_event: { id: "Kabar acara di komunitas", en: "Meet-up news in the community" },
  lost_pet: { id: "Mengumumkan hewan hilang. Bantu cari, ya.", en: "Announced a lost pet. Please help look for it." },
};

export function buildMessage(job: Job) {
  // One notification per sender and event: a newer one replaces the older.
  const tag = `${job.kind}-${job.ref ?? job.actor_id}`;
  return {
    message: {
      fid: job.device_id,
      notification: { title: job.community_name ?? job.actor_name, body: TEXT[job.kind][job.locale] ?? TEXT[job.kind].id },
      data: {
        kind: job.kind,
        actor_id: job.actor_id,
        actor_name: job.actor_name,
        ...(job.ref ? { ref: job.ref } : {}),
        ...(job.community_id ? { community_id: job.community_id, community_name: job.community_name ?? "" } : {}),
      },
      android: {
        priority: "HIGH",
        ttl: "86400s",
        notification: { channel_id: ANDROID_CHANNEL, tag, sound: "default" },
      },
      apns: {
        headers: { "apns-priority": "10", "apns-collapse-id": tag },
        payload: { aps: { sound: "default", "thread-id": tag } },
      },
    },
  };
}

export type Outcome = "sent" | "dead" | "drop" | "retry";

// Only UNREGISTERED (and a device of another Firebase project) means the
// device is gone. A bad request would fail again, so it is dropped.
export function classify(status: number, body: unknown): Outcome {
  if (status >= 200 && status < 300) return "sent";
  const details = (body as { error?: { details?: { errorCode?: string }[] } })?.error?.details ?? [];
  const code = details.map((d) => d?.errorCode).find(Boolean) ?? "";
  if (code === "UNREGISTERED" || code === "SENDER_ID_MISMATCH") return "dead";
  if (status === 400) return "drop";
  return "retry";
}

// A row is finished unless every device failed temporarily. When at least one
// device got it, it is not repeated (no duplicate alerts).
export function finished(results: { id: number; outcome: Outcome }[]): number[] {
  const byRow = new Map<number, Outcome[]>();
  for (const r of results) byRow.set(r.id, [...(byRow.get(r.id) ?? []), r.outcome]);
  return [...byRow].filter(([, o]) => o.includes("sent") || !o.includes("retry")).map(([id]) => id);
}
