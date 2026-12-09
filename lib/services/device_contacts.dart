import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_contacts/flutter_contacts.dart';

/// Reads emails and phone numbers from the phone's address book, after the
/// user agreed in the app and granted the system permission. Nothing is
/// stored; the caller hashes the values immediately.
typedef ContactReader =
    Future<({List<String> emails, List<String> phones})?> Function();

bool get deviceContactsSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

Future<({List<String> emails, List<String> phones})?>
readDeviceContacts() async {
  if (!deviceContactsSupported) return null;
  final status = await FlutterContacts.permissions.request(PermissionType.read);
  if (status != PermissionStatus.granted &&
      status != PermissionStatus.limited) {
    return null;
  }
  final contacts = await FlutterContacts.getAll(
    properties: {ContactProperty.phone, ContactProperty.email},
  );
  return (
    emails: [
      for (final c in contacts)
        for (final e in c.emails) e.address,
    ],
    phones: [
      for (final c in contacts)
        for (final p in c.phones) p.number,
    ],
  );
}
