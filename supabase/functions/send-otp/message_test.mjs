// node --experimental-strip-types supabase/functions/send-otp/message_test.mjs
import assert from 'node:assert/strict';
const { codeRequest, whatsappMessage } = await import('./message.ts');

const user = { id: 'u1', new_phone: '6281234567890' };
const r = codeRequest({ user, sms: { otp: '123456', phone: '+6281234567890' } });
assert.deepEqual(r, { userId: 'u1', phone: '6281234567890', otp: '123456' });
// A sign-in code or another number is not a change of number.
assert.equal(codeRequest({ user: { id: 'u1' }, sms: { otp: '123456', phone: '6281234567890' } }), null);
assert.equal(codeRequest({ user, sms: { otp: '123456', phone: '6281111111111' } }), null);

const m = whatsappMessage(r, 'kumpaw_kode', 'id');
assert.equal('messaging_account_id' in m, false);
assert.equal(m.template.components[1].parameters[0].text, '123456');
assert.equal(whatsappMessage(r, 'kumpaw_kode', 'id', '42').messaging_account_id, '42');
console.log('ok');
