import 'package:flutter_test/flutter_test.dart';
import 'package:liveza_mobile/live.dart';

void main() {
  test('swipe order: keeps the Inicio row order, the tapped LIVE first only without a row', () {
    final row = [{'id': 'a'}, {'id': 'b'}, {'id': 'c'}];
    expect(swipeOrder('b', row), ['a', 'b', 'c']); // b en su lugar: a queda a la derecha
    expect(swipeOrder('z', row), ['z', 'a', 'b', 'c']); // terminó o no está en la fila
    expect(swipeOrder('z', null), ['z']); // desde la tienda o un aviso: el resto llega después
  });

  test('showcase: the list from the server, or the single pinned product from an older one', () {
    expect(showcaseOf({'showcase': [{'id': 'b'}, {'id': 'a'}]}).map((p) => p['id']), ['b', 'a']);
    expect(showcaseOf({'pinned': {'id': 'a'}}).map((p) => p['id']), ['a']);
    expect(showcaseOf({'pinned': null}), isEmpty);
  });
}
