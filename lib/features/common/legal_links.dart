// 1.0.13 store readiness: the public pages (Firebase Hosting, Claude/hosting/public) and the contact address, in one
// place for Settings > About, the advanced features sheet, the packs screen and the Terms of Use prompt.
abstract final class LegalLinks {
  static const String site = 'https://recipe-14bb2.web.app';
  static const String privacy = '$site/privacy';
  static const String terms = '$site/terms';
  static const String deleteAccount = '$site/delete-account';
  static const String contactEmail = 'todd@bluegrass.digital';
  static const String contactUrl = 'mailto:$contactEmail?subject=Coquina';
}
