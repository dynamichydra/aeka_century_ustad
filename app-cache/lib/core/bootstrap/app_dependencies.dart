import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/data/repositories/auth_repository.dart';
import 'package:century_ai/data/repositories/product_repository.dart';
import 'package:century_ai/data/repositories/tips_repository.dart';
import 'package:century_ai/data/repositories/user_profile_repository.dart';
import 'package:century_ai/data/repositories/upload_repository.dart';
import 'package:century_ai/data/services/api_service.dart';
import 'package:century_ai/data/services/token_service.dart';

class AppDependencies {
  final ApiService apiService;
  final AuthRepository authRepository;
  final UserProfileRepository userProfileRepository;
  final ProductRepository productRepository;
  final TipsRepository tipsRepository;
  final UploadRepository uploadRepository;
  final TokenService tokenService;

  AppDependencies._({
    required this.apiService,
    required this.authRepository,
    required this.userProfileRepository,
    required this.productRepository,
    required this.tipsRepository,
    required this.uploadRepository,
    required this.tokenService,
  });

  factory AppDependencies.create() {
    final api = ApiService();
    return AppDependencies._(
      apiService: api,
      authRepository: AuthRepository(),
      userProfileRepository: UserProfileRepository(ApiClient.shared),
      productRepository: ProductRepository(api),
      tipsRepository: TipsRepository(api),
      uploadRepository: UploadRepository(api),
      tokenService: TokenService(ApiClient.shared.dio),
    );
  }
}
