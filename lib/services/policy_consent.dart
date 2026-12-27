import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Version of the Terms & Conditions and Privacy Policy a new user agrees to,
/// logged with each consent. Keep in step with VERSI in legal/entity.json.
const policyConsentVersion = 'terms-privacy-1.17';

/// Sign-up metadata: records the box ticked on the email sign-up form
/// (trigger in migration 035).
const signupConsentData = {'policy_consent': policyConsentVersion};

/// Whether a signed-in user still has to agree to the policies.
abstract class PolicyConsent {
  Future<bool> needed();
  Future<void> accept();

  /// Refusing: removes the account that Google/Facebook/Apple just created.
  Future<void> refuse();
  Future<void> signOut();
}

class SupabasePolicyConsent implements PolicyConsent {
  final SupabaseClient db;
  final String uid;

  /// Deletes the account and everything in it (Backend.deleteAccount).
  final Future<void> Function() deleteAccount;
  const SupabasePolicyConsent(this.db, this.uid, {required this.deleteAccount});

  String get _key => 'policy_consent_ok_$uid';

  @override
  Future<bool> needed() async {
    // Asked once per device, so later starts neither wait nor need a network.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_key) == true) return false;
    try {
      if (await db.rpc('policy_consent_needed') == true) return true;
    } on PostgrestException catch (e) {
      // Database without migration 035: there is nothing to record yet.
      if (e.code == 'PGRST202') return false;
      rethrow;
    }
    await prefs.setBool(_key, true);
    return false;
  }

  @override
  Future<void> accept() async {
    await db.rpc(
      'accept_policies',
      params: {'consent_version': policyConsentVersion},
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, true);
  }

  @override
  Future<void> refuse() async {
    await deleteAccount();
    await signOut();
  }

  @override
  Future<void> signOut() => db.auth.signOut();
}
