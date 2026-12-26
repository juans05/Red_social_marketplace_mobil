import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/team.dart';

void main() {
  test('storeCan hides what the server would refuse', () {
    expect(storeCan({'role': 'OWNER', 'permissions': []}, 'MONEY'), true);
    expect(storeCan({'role': 'ADMIN', 'permissions': ['LIVE']}, 'OFFERS'), true);
    expect(storeCan({'role': 'ADMIN', 'permissions': ['ORDERS']}, 'OFFERS'), false);
    expect(storeCan({'role': 'PRESENTER', 'permissions': ['SHOWCASE']}, 'LIVE'), true);
    expect(storeCan({'role': 'PRESENTER', 'permissions': ['SHOWCASE', 'ORDERS']}, 'ORDERS'), false);
    expect(storeCan(null, 'PRODUCTS'), false);
  });
}
