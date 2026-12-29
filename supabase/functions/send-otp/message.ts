export type CodeRequest = { userId: string; phone: string; otp: string };

/** The code to send, or null when this is not a number change of an existing
 * account. During a change Auth sets user.new_phone to the number in sms. */
export function codeRequest(payload: unknown): CodeRequest | null {
  // deno-lint-ignore no-explicit-any
  const p = payload as any;
  const digits = (v: unknown) => String(v ?? "").replace(/^\+/, "");
  const phone = digits(p?.user?.new_phone);
  const userId = p?.user?.id, otp = p?.sms?.otp;
  if (!phone || typeof userId !== "string" || typeof otp !== "string" || !/^[0-9]{6,10}$/.test(otp)) return null;
  // Missing sms.phone or another number: a sign-in code, not a change.
  if (digits(p.sms.phone) !== phone) return null;
  return { userId, phone, otp };
}

/** WhatsApp authentication template with a "copy code" button: the code goes
 * in the body and in the button. */
export function whatsappMessage(r: CodeRequest, template: string, lang: string, account?: string) {
  const code = [{ type: "text", text: r.otp }];
  return {
    messaging_product: "whatsapp",
    // Which account sends, for a number shared by several Messaging accounts.
    ...(account ? { messaging_account_id: account } : {}),
    recipient_type: "individual",
    to: r.phone,
    type: "template",
    template: {
      name: template,
      language: { code: lang },
      components: [
        { type: "body", parameters: code },
        { type: "button", sub_type: "url", index: "0", parameters: code },
      ],
    },
  };
}
