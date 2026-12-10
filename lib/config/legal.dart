/// Kumpaw's policies. Source: legal/*.md, built by tool/build_legal.py into
/// `assets/legal/<slug>.md` (shown in the app, offline) and
/// `branding/web/legal/<slug>.html` (published with the web app).
const legalDocuments = <(String slug, String title)>[
  ('privacy', 'Kebijakan Privasi'),
  ('terms', 'Syarat & Ketentuan'),
  ('community', 'Pedoman Komunitas'),
  ('merchant', 'Ketentuan Merchant'),
  ('promotions', 'Kebijakan Promo & Sponsor'),
  ('payments', 'Pembayaran, Pembatalan & Refund'),
  ('delete-account', 'Hapus Akun'),
];

/// Web copies live next to the web app. Override with LEGAL_BASE_URL when the
/// site moves (e.g. to a custom domain).
const legalBaseUrl = String.fromEnvironment(
  'LEGAL_BASE_URL',
  defaultValue: 'https://deepsdog.github.io/pet-app-alpha/legal',
);

String legalTitle(String slug) => legalDocuments
    .firstWhere((d) => d.$1 == slug, orElse: () => (slug, slug))
    .$2;

String legalAsset(String slug) => 'assets/legal/$slug.md';

/// Public web address of a policy.
Uri legalUrl(String slug) => Uri.parse('$legalBaseUrl/$slug.html');
