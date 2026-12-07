
/* -- App Image Strings -- */

/// This class contains all the App Images in String formats.
class TImages {

  // -- App Logos
  static const String darkAppLogo = "assets/logos/CenturyDecoratives_Logo.png";
  static const String lightAppLogo = "assets/logos/CenturyDecoratives_Logo.png";
  static const String smallLogo = "assets/logos/small_logo.png";

  // -- Default Images
  static const String defaultImage = "assets/images/content/default_image.png";
  static const String defaultSingleImageIcon = "assets/images/content/default-image-icon.png";
  static const String defaultMultiImageIcon = "assets/images/content/default-images-icon.png";
  static const String defaultAttributeColorsImageIcon = "assets/images/content/tiny-color-palette.png";
  static const String defaultVariationImageIcon = "assets/images/content/tiny-man-maintaining-a-work-life-balance.png";
  static const String blankImageFull = "assets/images/vectors/blank_img_full_width.png";
  static const String blankImage = "assets/images/vectors/blank_img.png";

  // -- Social Logos
  static const String google = "assets/logos/google-icon.png";
  static const String facebook = "assets/logos/facebook-icon.png";

  // -- Category Icons
  static const String sportIcon = "assets/images/content/default-image-icon.png";
  static const String clothIcon = "assets/images/content/default-image-icon.png";
  static const String shoeIcon = "assets/images/content/default-image-icon.png";
  static const String cosmeticsIcon = "assets/images/content/default-image-icon.png";
  static const String animalIcon = "assets/images/content/default-image-icon.png";
  static const String toyIcon = "assets/images/content/default-image-icon.png";
  static const String furnitureIcon = "assets/images/content/default-image-icon.png";
  static const String jeweleryIcon = "assets/images/content/default-image-icon.png";
  static const String electronicsIcon = "assets/images/content/default-image-icon.png";

  // -- Brand Icons
  static const String nikeLogo = "assets/images/content/default-image-icon.png";
  static const String adidasLogo = "assets/images/content/default-image-icon.png";
  static const String appleLogo = "assets/images/content/default-image-icon.png";
  static const String jordanLogo = "assets/images/content/default-image-icon.png";
  static const String pumaLogo = "assets/images/content/default-image-icon.png";
  static const String zaraLogo = "assets/images/content/default-image-icon.png";
  static const String kenwoodLogo = "assets/images/content/default-image-icon.png";
  static const String hermanMillerLogo = "assets/images/content/default-image-icon.png";
  static const String ikeaLogo = "assets/images/content/default-image-icon.png";
  static const String acerlogo = "assets/images/content/default-image-icon.png";

  static const String searchIcon = "assets/images/vectors/search_icon.png";
  static const String homeInputRightIcon = "assets/images/vectors/home_input_right_icon.png";


  // -- Product Reviews
  static const String userProfileImage1 = "assets/images/content/user.png";
  static const String userProfileImage2 = "assets/images/content/user.png";
  static const String userProfileImage3 = "assets/images/content/user.png";

  //Banners
  static const String promoBanner1 = "assets/images/content/default_image.png";
  static const String promoBanner2 = "assets/images/content/default_image.png";
  static const String promoBanner3 = "assets/images/content/default_image.png";
  static const String banner1 = "assets/images/content/default_image.png";
  static const String banner2 = "assets/images/content/default_image.png";
  static const String banner3 = "assets/images/content/default_image.png";
  static const String banner4 = "assets/images/content/default_image.png";
  static const String banner5 = "assets/images/content/default_image.png";
  static const String banner6 = "assets/images/content/default_image.png";
  static const String banner7 = "assets/images/content/default_image.png";
  static const String banner8 = "assets/images/content/default_image.png";


  //Profile
  static const String user = "assets/images/content/user_profile.png";

  // -- Payment Methods
  static const String applePay = "assets/icons/payment_methods/apple-pay.png";
  static const String googlePay = "assets/icons/payment_methods/google-pay.png";
  static const String creditCard = "assets/icons/payment_methods/credit-card.png";
  static const String masterCard = "assets/icons/payment_methods/master-card.png";
  static const String paypal = "assets/icons/payment_methods/paypal.png";
  static const String visa = "assets/icons/payment_methods/visa.png";
  static const String paystack = "assets/icons/payment_methods/paystack.png";
  static const String paytm = "assets/icons/payment_methods/paytm.png";
  static const String successfulPaymentIcon = "assets/icons/payment_methods/successful_payment_icon.png";
}

class ProductImageModel {
  final String id;
  final String? furnitureId;
  final String? itemId;
  final String name;
  final String image; // Contains asset path or network URL
  final String? originalImageUrl;
  final bool isTrending;
  final String? category;
  final String? subcategory;
  final String? nestedSubcategory;
  final bool isNetwork;
  final bool isFavorite;
  /// "INTERIOR" or "EXTERIOR" — from the API's applicationType field
  final String? applicationType;

  ProductImageModel({
    required this.id,
    this.furnitureId,
    this.itemId,
    required this.name,
    required this.image,
    this.originalImageUrl,
    required this.isTrending,
    this.category,
    this.subcategory,
    this.nestedSubcategory,
    this.isNetwork = false,
    this.isFavorite = false,
    this.applicationType,
  });

  bool get isNetworkImage => image.startsWith('http') || isNetwork;

  /// Returns true if this product/image is for exterior use.
  bool get isExterior => applicationType?.toUpperCase() == 'EXTERIOR';

  ProductImageModel copyWith({
    String? id,
    String? furnitureId,
    String? itemId,
    String? name,
    String? image,
    String? originalImageUrl,
    bool? isTrending,
    String? category,
    String? subcategory,
    String? nestedSubcategory,
    bool? isNetwork,
    bool? isFavorite,
    String? applicationType,
  }) {
    return ProductImageModel(
      id: id ?? this.id,
      furnitureId: furnitureId ?? this.furnitureId,
      itemId: itemId ?? this.itemId,
      name: name ?? this.name,
      image: image ?? this.image,
      originalImageUrl: originalImageUrl ?? this.originalImageUrl,
      isTrending: isTrending ?? this.isTrending,
      category: category ?? this.category,
      subcategory: subcategory ?? this.subcategory,
      nestedSubcategory: nestedSubcategory ?? this.nestedSubcategory,
      isNetwork: isNetwork ?? this.isNetwork,
      isFavorite: isFavorite ?? this.isFavorite,
      applicationType: applicationType ?? this.applicationType,
    );
  }
}

