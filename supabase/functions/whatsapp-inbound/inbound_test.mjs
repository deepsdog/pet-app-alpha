// node --experimental-strip-types supabase/functions/whatsapp-inbound/inbound_test.mjs
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
const { inboundTexts, signedByMeta } = await import('./inbound.ts');

const wrap = (messages, field = 'messages') => ({
  object: 'whatsapp_business_account',
  entry: [{ changes: [{ field, value: { metadata: { display_phone_number: '+62 812-0000-0000' }, messages } }] }],
});
const text = { type: 'text', text: { body: 'hai' } };
assert.deepEqual(inboundTexts(wrap([{ ...text, from: '6281234567890' }])), [{ to: '6281200000000', from: '6281234567890', text: 'hai' }]);
// A user with a username: no phone number in the webhook.
assert.equal(inboundTexts(wrap([{ ...text, from_user_id: 'ID.123' }]))[0].from, null);
// Messages for Legaline (same number) never reach the database.
const lgl = { type: 'text', from: '6281234567890', text: { body: 'Kode saya: lgl-0A1B2C3D4E' } };
assert.deepEqual(inboundTexts(wrap([lgl])), []);
assert.equal(inboundTexts(wrap([lgl, { ...text, from: '6281234567890' }])).length, 1);
// Statuses, media and other objects are ignored.
assert.deepEqual(inboundTexts(wrap(undefined)), []);
assert.deepEqual(inboundTexts(wrap([{ type: 'image', from: '62811' }])), []);
assert.deepEqual(inboundTexts(wrap([text], 'account_update')), []);
assert.deepEqual(inboundTexts({ object: 'page' }), []);
assert.deepEqual(inboundTexts(null), []);

const raw = new TextEncoder().encode('{"a":1}');
const good = 'sha256=' + createHmac('sha256', 's3cret').update(raw).digest('hex');
assert.equal(await signedByMeta('s3cret', raw, good), true);
assert.equal(await signedByMeta('other', raw, good), false);
assert.equal(await signedByMeta('s3cret', new TextEncoder().encode('{"a":2}'), good), false);
assert.equal(await signedByMeta('s3cret', raw, null), false);
assert.equal(await signedByMeta('', raw, good), false);
console.log('ok');
