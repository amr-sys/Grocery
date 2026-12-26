import 'package:flutter_test/flutter_test.dart';
import 'package:luxe_grocery/features/cart/models/cart_item.dart';
import 'package:luxe_grocery/features/checkout/models/order_model.dart';
import 'package:luxe_grocery/features/products/models/product.dart';
import 'package:luxe_grocery/features/profile/models/user_profile.dart';

void main() {
  group('Product.fromJson', () {
    test('parses exact Supabase Products columns with num price', () {
      final product = Product.fromJson({
        'id': 1,
        'created_at': '2026-11-24T18:19:10.667737+00:00',
        'Product_Name': 'Apple',
        'Price': 1.99,
        'Category': 'fruits',
        'Image_URL': 'https://cdn.dummyjson.com/product-images/groceries/apple/thumbnail.webp',
        'Quantity': 120,
      });

      expect(product.id, 1);
      expect(product.name, 'Apple');
      expect(product.price, 1.99);
      expect(product.formattedPrice, r'$1.99');
      expect(product.category, 'fruits');
      expect(product.displayCategory, 'Fruits');
      expect(product.quantity, 120);
      expect(product.inStock, isTrue);
    });

    test('handles string numeric price and null optional fields', () {
      final product = Product.fromJson({
        'id': '19',
        'Product_Name': 'Nescafe Coffee',
        'Price': '7.99',
        'Category': 'beverages:coffee',
        'Image_URL': '',
        'Quantity': null,
      });

      expect(product.id, 19);
      expect(product.price, 7.99);
      expect(product.imageUrl, isNull);
      expect(product.displayCategory, 'Beverages · Coffee');
      expect(product.quantity, 0);
      expect(product.inStock, isFalse);
    });
  });

  group('UserProfile.fromJson', () {
    test('parses public.profiles row and computes displayName', () {
      final profile = UserProfile.fromJson({
        'id': 'e44dfd69-317d-4914-9891-5340439aa16e',
        'email': 'mrwk29657@gmail.com',
        'full_name': 'Amr',
        'created_at': '2026-11-29T00:49:50.936486+00:00',
      });

      expect(profile.id, 'e44dfd69-317d-4914-9891-5340439aa16e');
      expect(profile.email, 'mrwk29657@gmail.com');
      expect(profile.fullName, 'Amr');
      expect(profile.displayName, 'Amr');
    });

    test('falls back to email username when full_name is missing', () {
      final profile = UserProfile.fromJson({
        'id': 'abc',
        'email': 'alex@example.com',
        'full_name': '   ',
      });

      expect(profile.displayName, 'alex');
    });
  });

  group('CartItem.fromJson', () {
    test('parses joined Products payload and calculates subtotal', () {
      final item = CartItem.fromJson({
        'id': 11,
        'user_id': 'e44dfd69-317d-4914-9891-5340439aa16e',
        'product_id': 2,
        'quantity': 3,
        'created_at': '2026-12-08T01:00:00Z',
        'Products': {
          'id': 2,
          'Product_Name': 'Milk',
          'Price': 3.49,
          'Category': 'dairy',
          'Image_URL': null,
          'Quantity': 42,
        },
      });

      expect(item.id, 11);
      expect(item.productId, 2);
      expect(item.quantity, 3);
      expect(item.product.name, 'Milk');
      expect(item.product.quantity, 42);
      expect(item.subtotal, closeTo(10.47, 0.001));
      expect(item.formattedSubtotal, r'$10.47');
    });
  });

  group('OrderModel.fromJson & CheckoutPricing', () {
    test('parses order payload and nested order_items snapshot', () {
      final order = OrderModel.fromJson({
        'id': '11111111-1111-1111-1111-111111111111',
        'user_id': 'e44dfd69-317d-4914-9891-5340439aa16e',
        'customer_name': 'Amr',
        'phone_number': '+20 100 555 0199',
        'delivery_address': '12 Nile Street, Apt 4',
        'city_area': 'Zamalek',
        'delivery_instructions': 'Call upon arrival',
        'subtotal': '15.98',
        'delivery_fee': 4.99,
        'total_amount': '20.97',
        'payment_method': 'cash_on_delivery',
        'payment_status': 'unpaid',
        'order_status': 'pending',
        'idempotency_key': '22222222-2222-4222-8222-222222222222',
        'created_at': '2026-12-09T20:00:00Z',
        'order_items': [
          {
            'id': '33333333-3333-4333-8333-333333333333',
            'order_id': '11111111-1111-1111-1111-111111111111',
            'product_id': 4,
            'product_name': 'Chicken Meat',
            'product_image': null,
            'unit_price': 7.99,
            'quantity': 2,
            'item_total': 15.98,
          },
        ],
      });

      expect(order.id, '11111111-1111-1111-1111-111111111111');
      expect(order.displayPaymentMethod, 'Cash on Delivery');
      expect(order.displayPaymentStatus, 'Unpaid');
      expect(order.displayOrderStatus, 'Pending');
      expect(order.formattedSubtotal, r'$15.98');
      expect(order.formattedDeliveryFee, r'$4.99');
      expect(order.formattedTotalAmount, r'$20.97');
      expect(order.totalUnits, 2);
      expect(order.items.single.productName, 'Chicken Meat');
      expect(order.items.single.formattedItemTotal, r'$15.98');
    });

    test('CheckoutPricing calculates delivery fee and rounded totals', () {
      expect(CheckoutPricing.calculateDeliveryFee(0), 0.0);
      expect(CheckoutPricing.calculateDeliveryFee(10.0), 4.99);
      expect(CheckoutPricing.calculateTotal(9.99), 14.98);
      expect(CheckoutPricing.formatCurrency(14.98), r'$14.98');
    });
  });
}
