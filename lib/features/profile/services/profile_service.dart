import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../authentication/services/network_error_helper.dart';
import '../models/user_profile.dart';

class ProfileException implements Exception {
  const ProfileException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Contract for reading and updating the signed-in user's profile.
/// Profile creation is handled automatically by the `auth.users` database trigger.
abstract class ProfileService {
  Future<UserProfile?> fetchCurrentProfile();
  Future<UserProfile> updateFullName(String fullName);
}

class SupabaseProfileService implements ProfileService {
  SupabaseProfileService(this._client);

  final SupabaseClient _client;

  static const _columns = 'id, email, full_name, created_at, updated_at';

  @override
  Future<UserProfile?> fetchCurrentProfile() async {
    final user = _client.auth.currentUser;
    if (user == null) return null;

    try {
      final data = await _client
          .from('profiles')
          .select(_columns)
          .eq('id', user.id)
          .maybeSingle();

      if (data == null) return null;
      return UserProfile.fromJson(data);
    } catch (e) {
      throw ProfileException(_friendlyError(e, 'Could not load your profile.'));
    }
  }

  @override
  Future<UserProfile> updateFullName(String fullName) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw const ProfileException('Please sign in again to update your profile.');
    }

    try {
      final data = await _client
          .from('profiles')
          .update({'full_name': fullName.trim()})
          .eq('id', user.id)
          .select(_columns)
          .single();

      return UserProfile.fromJson(data);
    } catch (e) {
      throw ProfileException(_friendlyError(e, 'Could not update your name.'));
    }
  }

  String _friendlyError(Object e, String fallback) {
    if (isSocketException(e) || e is TimeoutException) {
      return 'Unable to reach the server. Check your internet connection.';
    }
    if (e is PostgrestException) {
      if (e.code == '42501') {
        return 'You do not have permission to access this profile.';
      }
      return e.message.isNotEmpty ? e.message : fallback;
    }
    return fallback;
  }
}

/// Single place to choose the profile service implementation. Set in `main()`.
class ProfileServiceLocator {
  ProfileServiceLocator._();
  static late ProfileService instance;
}
