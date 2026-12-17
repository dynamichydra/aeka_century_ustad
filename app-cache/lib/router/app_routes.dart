abstract final class AppRoutes {
  // Auth flow (login -> otp -> home)
  static const startup = '/startup';
  static const login = '/login';
  static const otp = '/otp';
  static const loginLimitPreview = '/login/preview/limit';
  static const noAccountPreview = '/login/preview/no-account';
  static const accountDeactivated = '/login/deactivated';
  static const profileSetup = '/profile_setup';
  static const profile = '/profile';

  // Shell routes
  static const home = '/';
  static const heart = '/heart';
  static const tips = '/tips';

  // Main flow (home -> preview -> edit -> compare/finalize)
  static const camera = '/camera';
  static const imagePreview = '/image_preview';
  static const imageUploadPreview = '/image_upload_preview';
  static const imageEdit = '/image_edit_page';
  static const imageEditScroll = '/image_edit_scroll_page';
  static const imageColorPicker = '/image_color_picker';
  static const imageFinalize = '/image_finalize';

  static const compare = '/compare';
}
