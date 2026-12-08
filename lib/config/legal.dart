/// In-app policy links. PLACEHOLDERS: the policies are being drafted
/// separately. Set LEGAL_BASE_URL (dart-define) once they are published;
/// until then the app shows "segera tersedia / coming soon".
const legalBaseUrl = String.fromEnvironment('LEGAL_BASE_URL');

const legalDocuments = <(String slug, String title)>[
  ('privacy', 'Kebijakan Privasi / Privacy Policy'),
  ('terms', 'Syarat & Ketentuan / Terms of Service'),
  ('community', 'Pedoman Komunitas / Community Guidelines'),
  ('merchant', 'Ketentuan Merchant / Merchant Terms'),
  ('promotions', 'Kebijakan Promo & Sponsor / Promotions & Sponsorship Policy'),
  (
    'payments',
    'Pembayaran, Pembatalan & Refund / Payments, Cancellation & Refunds',
  ),
];

/// Returns the URL of a policy, or null while it is not yet published.
Uri? legalUrl(String slug) =>
    legalBaseUrl.isEmpty ? null : Uri.parse('$legalBaseUrl/$slug');
