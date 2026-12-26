import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/filters.dart';

void main() {
  test('los filtros vacíos no viajan y los acentos se codifican', () {
    expect(productsPath({'q': ' ', 'district': null, 'minPrice': ''}), '/products');
    expect(productsPath({'q': 'polo', 'district': 'Breña', 'maxPrice': '50'}), '/products?q=polo&district=Bre%C3%B1a&maxPrice=50');
  });
}
