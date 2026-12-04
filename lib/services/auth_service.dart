import 'package:flutter/foundation.dart' show debugPrint;

import 'api_service.dart';
import '../auth/staff_screen_access.dart';
import '../models/auth_model.dart';
import '../models/branch_option.dart';
import '../models/pos_session.dart';
import '../utils/password_reset_rules.dart';
import 'baiguullaga_service.dart';
import 'pos_settings_service.dart';
import 'terminal_hardware_service.dart';
import 'terminal_session_store.dart';

UserRole roleHintFromAccess(StaffScreenAccess access) {
  if (access.hasFullAccess) return UserRole.admin;
  final narrowStaff = !access.allowsPosSystem &&
      !access.allowsAguulakh &&
      !access.allowsKhariltsagch;
  if (access.allowsKiosk && narrowStaff) {
    return UserRole.cashier;
  }
  if (access.allowsMobile &&
      !access.allowsKiosk &&
      narrowStaff) {
    return UserRole.cashier;
  }
  return UserRole.manager;
}

class AuthService {
  final ApiService _apiService;
  final BaiguullagaService _baiguullagaService;

  AuthService({
    ApiService? apiService,
    BaiguullagaService? baiguullagaService,
  })  : _apiService = apiService ?? posApiService,
        _baiguullagaService =
            baiguullagaService ?? BaiguullagaService(apiService: apiService ?? posApiService);

  /// Fetches org details (`baiguullaga.ner`) and resolves branch ID if missing.
  Future<PosSession?> _resolvePosSession(Map<String, dynamic>? userData) async {
    final base = PosSession.tryParse(userData);
    if (base == null) return null;

    final updatedAjiltan = Map<String, dynamic>.from(base.ajiltan);
    String? resolvedSalbarId;

    try {
      final orgDoc = await _baiguullagaService.fetchBaiguullagaDoc(base.baiguullagiinId);
      if (orgDoc != null) {
        final orgName = orgDoc['ner'] ?? orgDoc['name'];
        if (orgName != null && orgName.toString().trim().isNotEmpty) {
          updatedAjiltan['baiguullagiinNer'] = orgName.toString().trim();
        }
        final sal = orgDoc['salbaruud'];
        if (sal is List && sal.isNotEmpty) {
          final first = sal.first;
          if (first is Map) {
            resolvedSalbarId = first['_id']?.toString();
          } else if (first is String) {
            resolvedSalbarId = first;
          }
        }
      }
    } catch (_) {}

    final sal = userData?['salbaruud'];
    final finalSalbarId = (sal is List && sal.isNotEmpty)
        ? base.salbariinId
        : (resolvedSalbarId ?? base.salbariinId);

    return PosSession(
      baiguullagiinId: base.baiguullagiinId,
      salbariinId: finalSalbarId,
      ajiltan: updatedAjiltan,
    );
  }

  /// Branch picker: 2+ IDs on [userData.salbaruud], or for **AdminEsekh** 2+ салбар
  /// on the [baiguullaga] document (via [PosSettingsService.fetchSalbaruud]).
  /// Admins often have 0–1 `salbaruud` on the staff row while the org has many.
  Future<List<BranchOption>?> _resolveBranchOptionsAfterLogin(
    Map<String, dynamic>? userData,
    PosSession? posSession,
  ) async {
    if (userData == null) return null;
    final bid = (posSession?.baiguullagiinId ??
            userData['baiguullagiinId']?.toString() ??
            '')
        .trim();

    List<Map<String, dynamic>> orgRows = [];
    if (bid.isNotEmpty) {
      try {
        final settings = PosSettingsService(api: _apiService);
        orgRows = await settings.fetchSalbaruud(bid);
      } catch (_) {}
    }

    final fromEmployee = BranchOption.parseList(
      userData['salbaruud'],
      orgSalbaruud: orgRows,
    );

    final isAdmin = userData['AdminEsekh'] == true || userData['adminEsekh'] == true;

    if (isAdmin) {
      if (orgRows.isNotEmpty) {
        final fromOrg = BranchOption.parseList(orgRows);
        if (fromOrg.isNotEmpty) return fromOrg;
      }
      return fromEmployee.isNotEmpty ? List<BranchOption>.from(fromEmployee) : null;
    }

    // Non-admin staff: strictly restrict to branches in `userData['salbaruud']`.
    if (fromEmployee.isEmpty) return const <BranchOption>[];
    if (orgRows.isNotEmpty) {
      final fromOrg = BranchOption.parseList(orgRows);
      final allowedIds = fromEmployee.map((b) => b.id).toSet();
      final filtered = fromOrg.where((b) => allowedIds.contains(b.id)).toList();
      if (filtered.isNotEmpty) return filtered;
    }
    return List<BranchOption>.from(fromEmployee);
  }

  /// Terminal (kiosk) hardware vs. a plain phone — gates auto-login session
  /// persistence in [TerminalSessionStore] (only terminals need to survive
  /// [BackgroundWatchdogService]-triggered restarts / reboots without a human).
  Future<bool> _isTerminalDevice() async {
    final hw = await TerminalHardwareInfo.probe();
    final result = hw.isPosTerminal;
    debugPrint(
        '>>> [AuthService] _isTerminalDevice: kind=${hw.kind} manufacturer=${hw.manufacturer} model=${hw.model} -> $result');
    return result;
  }

  /// Login with username and password
  /// Corresponds to: newterya(khereglech: { burtgeliinDugaar, nuutsUg, namaigsana })
  Future<AuthResult> login({
    required String username,
    required String password,
    bool rememberMe = false,
  }) async {
    try {
      final isTerminal = await _isTerminalDevice();

      final response = await _apiService.post<Map<String, dynamic>>(
        '/ajiltanNevtrey',
        body: {
          'burtgeliinDugaar': username,
          'nuutsUg': password,
          'namaigsana': rememberMe,
          'device': isTerminal ? 'terminal' : 'mobile',
        },
        parser: (data) => data as Map<String, dynamic>,
      );

      if (response.success && response.data != null) {
        final token = response.data!['token'] as String?;
        final userData = response.data!['result'] as Map<String, dynamic>?;
        final organizations =
            response.data!['baiguullagiinJagsaalt'] as List<dynamic>?;

        if (token != null) {
          final requires2fa = response.data!['requires2FA'] == true;
          // When 2FA is pending, `result` may be omitted until verification — enforce
          // permission map there; otherwise check on this response.
          final skipPermissionCheck = requires2fa && userData == null;
          if (!skipPermissionCheck &&
              StaffScreenAccess.isPermissionConfigurationMissing(userData)) {
            return AuthResult.error('Эрхийн тохиргоо хийгдээгүй байна.');
          }

          // Set token for future requests
          _apiService.setToken(token);
          posApiService.setToken(token);

          final staffAccess = StaffScreenAccess.fromAjiltan(userData);
          final user = User(
            id: userData?['_id'] ?? userData?['id'] ?? '',
            username: userData?['burtgeliinDugaar'] ?? username,
            name: userData?['ner'] ?? userData?['name'] ?? '',
            email: userData?['mail']?.toString() ?? userData?['email']?.toString(),
            phone: userData?['utas'] ?? userData?['phone'],
            isTwoFactorEnabled: userData?['isTwoFactorEnabled'] ?? false,
            isBiometricEnabled: userData?['isBiometricEnabled'] ?? false,
            createdAt: DateTime.tryParse(userData?['burtgesenOgnoo'] ??
                    userData?['createdAt'] ??
                    '') ??
                DateTime.now(),
            role: roleHintFromAccess(staffAccess),
          );

          final posSession = await _resolvePosSession(userData);
          final branchOptions = await _resolveBranchOptionsAfterLogin(
            userData,
            posSession,
          );

          if (isTerminal && posSession != null) {
            await TerminalSessionStore.instance.persist(
              token: token,
              baiguullagiinId: posSession.baiguullagiinId,
              salbariinId: posSession.salbariinId,
              ajiltan: posSession.ajiltan,
            );
          }

          final previousDevice =
              response.data!['umnukhTukhuurumj'] as String?;
          final previousDeviceNotice =
              response.data!['umnukhTukhuurumjMsg'] as String?;

          return AuthResult.success(
            user: user,
            token: token,
            requiresTwoFactor: response.data!['requires2FA'] ?? false,
            organizations: organizations?.cast<Map<String, dynamic>>(),
            posSession: posSession,
            staffAccess: staffAccess,
            branchOptions: branchOptions,
            previousDevice: previousDevice,
            previousDeviceNotice: previousDeviceNotice,
          );
        }
      }

      return AuthResult.error(response.message ?? 'Login failed');
    } on ApiException catch (e) {
      return AuthResult.error(e.message);
    } catch (_) {
      return AuthResult.error('Алдаа гарлаа. Дахин оролдоно уу.');
    }
  }

  /// Verify 2FA code
  /// Corresponds to: 2FA verification step
  Future<AuthResult> verifyTwoFactor({
    required String username,
    required String code,
  }) async {
    try {
      final isTerminal = await _isTerminalDevice();

      final response = await _apiService.post<Map<String, dynamic>>(
        '/batalgaajuulalt2FA',
        body: {
          'burtgeliinDugaar': username,
          'code': code,
        },
        parser: (data) => data as Map<String, dynamic>,
      );

      if (response.success && response.data != null) {
        final token = response.data!['token'] as String?;

        if (token != null) {
          final userData = response.data!['result'] as Map<String, dynamic>?;
          if (StaffScreenAccess.isPermissionConfigurationMissing(userData)) {
            return AuthResult.error('Эрхийн тохиргоо хийгдээгүй байна.');
          }

          _apiService.setToken(token);
          posApiService.setToken(token);

          final staffAccess = StaffScreenAccess.fromAjiltan(userData);
          final user = userData != null
              ? User(
                  id: userData['_id'] ?? userData['id'] ?? '',
                  username: userData['burtgeliinDugaar'] ?? '',
                  name: userData['ner'] ?? userData['name'] ?? '',
                  email: userData['mail']?.toString() ??
                      userData['email']?.toString(),
                  phone: userData['utas'] ?? userData['phone'],
                  isTwoFactorEnabled:
                      userData['isTwoFactorEnabled'] ?? false,
                  isBiometricEnabled:
                      userData['isBiometricEnabled'] ?? false,
                  createdAt: DateTime.tryParse(userData['burtgesenOgnoo'] ??
                          userData['createdAt'] ??
                          '') ??
                      DateTime.now(),
                  role: roleHintFromAccess(staffAccess),
                )
              : null;
          final posSession = await _resolvePosSession(userData);
          final branchOptions = await _resolveBranchOptionsAfterLogin(
            userData,
            posSession,
          );

          if (isTerminal && posSession != null) {
            await TerminalSessionStore.instance.persist(
              token: token,
              baiguullagiinId: posSession.baiguullagiinId,
              salbariinId: posSession.salbariinId,
              ajiltan: posSession.ajiltan,
            );
          }

          return AuthResult.success(
            user: user,
            token: token,
            posSession: posSession,
            staffAccess: staffAccess,
            branchOptions: branchOptions,
          );
        }
      }

      return AuthResult.error(response.message ?? '2FA verification failed');
    } on ApiException catch (e) {
      return AuthResult.error(e.message);
    } catch (_) {
      return AuthResult.error('Алдаа гарлаа. Дахин оролдоно уу.');
    }
  }

  /// Logout
  /// Corresponds to: garya()
  Future<void> logout() async {
    try {
      await _apiService.post(
        '/garah',
        body: {},
      );
    } finally {
      _apiService.clearToken();
      posApiService.clearToken();
      await TerminalSessionStore.instance.clear();
    }
  }

  /// Get user permissions
  /// Corresponds to: baiguulgiinErkhiinJagsaalt
  Future<List<String>> getPermissions(String organizationId) async {
    try {
      final response = await _apiService.get<List<dynamic>>(
        '/erkh/$organizationId',
        parser: (data) => data as List<dynamic>,
      );

      if (response.success && response.data != null) {
        return response.data!.cast<String>();
      }

      return [];
    } catch (e) {
      return [];
    }
  }

  /// Check if token is valid
  Future<bool> validateToken() async {
    try {
      final response = await _apiService.get<Map<String, dynamic>>(
        '/batalgaajuulahToken',
        parser: (data) => data as Map<String, dynamic>,
      );

      return response.success;
    } catch (e) {
      return false;
    }
  }

  /// Update user profile
  Future<bool> updateProfile(Map<String, dynamic> updates) async {
    try {
      final response = await _apiService.put<Map<String, dynamic>>(
        '/profile',
        body: updates,
        parser: (data) => data as Map<String, dynamic>,
      );

      return response.success;
    } catch (e) {
      return false;
    }
  }

  /// Change password
  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      final response = await _apiService.post<Map<String, dynamic>>(
        '/nuutsUgShinechleh',
        body: {
          'odoogiinNuutsUg': currentPassword,
          'shineNuutsUg': newPassword,
        },
        parser: (data) => data as Map<String, dynamic>,
      );

      return response.success;
    } catch (e) {
      return false;
    }
  }

  /// Request password reset.
  ///
  /// Амжилттай бол `null`, эс бол хэрэглэгчид харуулах шалтгаан
  /// (жишээ нь "Бүртгэлгүй дугаар байна").
  Future<String?> requestPasswordReset(String phone) async {
    try {
      final response = await _apiService.post<Map<String, dynamic>>(
        '/nuutsUgMartasan',
        body: {
          'utas': phone,
        },
        parser: (data) => data as Map<String, dynamic>,
      );

      return response.success
          ? null
          : PasswordResetRules.phoneLookupError(response.message);
    } on ApiException catch (e) {
      return PasswordResetRules.phoneLookupError(e.message, code: e.code);
    } catch (e) {
      return PasswordResetRules.phoneLookupError(null);
    }
  }

  /// Reset password with code
  Future<bool> resetPassword({
    required String phone,
    required String code,
    required String newPassword,
  }) async {
    try {
      final response = await _apiService.post<Map<String, dynamic>>(
        '/nuutsUgMartasanBatalgaajuulakh',
        body: {
          'utas': phone,
          'otp': code,
          'nuutsUg': newPassword,
        },
        parser: (data) => data as Map<String, dynamic>,
      );

      return response.success;
    } catch (e) {
      return false;
    }
  }
}

class AuthResult {
  final bool success;
  final User? user;
  final String? token;
  final String? error;
  final bool requiresTwoFactor;
  final List<Map<String, dynamic>>? organizations;
  final PosSession? posSession;
  final StaffScreenAccess? staffAccess;
  /// When the staff (or admin + org) has more than one салбар to pick, client shows
  /// [BranchSelectScreen] before POS.
  final List<BranchOption>? branchOptions;
  final String? previousDevice;
  final String? previousDeviceNotice;

  const AuthResult._({
    required this.success,
    this.user,
    this.token,
    this.error,
    this.requiresTwoFactor = false,
    this.organizations,
    this.posSession,
    this.staffAccess,
    this.branchOptions,
    this.previousDevice,
    this.previousDeviceNotice,
  });

  factory AuthResult.success({
    User? user,
    required String token,
    bool requiresTwoFactor = false,
    List<Map<String, dynamic>>? organizations,
    PosSession? posSession,
    StaffScreenAccess? staffAccess,
    List<BranchOption>? branchOptions,
    String? previousDevice,
    String? previousDeviceNotice,
  }) =>
      AuthResult._(
        success: true,
        user: user,
        token: token,
        requiresTwoFactor: requiresTwoFactor,
        organizations: organizations,
        posSession: posSession,
        staffAccess: staffAccess,
        branchOptions: branchOptions,
        previousDevice: previousDevice,
        previousDeviceNotice: previousDeviceNotice,
      );

  factory AuthResult.error(String error) => AuthResult._(
        success: false,
        error: error,
      );
}

final authService = AuthService();
