import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../authentication/services/network_error_helper.dart';
import '../models/product.dart';

class ProductException implements Exception {
  const ProductException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Contract for fetching grocery products.
abstract class ProductService {
  Future<List<Product>> fetchProducts({String? category});
}

class SupabaseProductService implements ProductService {
  SupabaseProductService(this._client);

  final SupabaseClient _client;

  static const _columns = 'id, created_at, Product_Name, Price, Category, Image_URL, Quantity';

  @override
  Future<List<Product>> fetchProducts({String? category}) async {
    try {
      var query = _client.from('Products').select(_columns);
      if (category != null && category.trim().isNotEmpty) {
        query = query.eq('Category', category);
      }
      final rows = await query.order('id', ascending: true);
      return rows.map((row) => Product.fromJson(row)).toList(growable: false);
    } catch (e) {
      throw ProductException(_friendlyError(e));
    }
  }

  String _friendlyError(Object e) {
    if (isSocketException(e) || e is TimeoutException) {
      return 'Unable to load groceries. Check your internet connection and try again.';
    }
    if (e is PostgrestException) {
      if (e.code == '42501') {
        return 'Products are currently unavailable due to access permissions.';
      }
      return e.message.isNotEmpty
          ? e.message
          : 'Could not load products from the store.';
    }
    return 'Something went wrong while loading products. Please try again.';
  }
}

/// Single place to choose the product service implementation. Set in `main()`.
class ProductServiceLocator {
  ProductServiceLocator._();
  static late ProductService instance;
}
