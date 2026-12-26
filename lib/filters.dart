// Categoría, distrito y precio: los filtros de la Tienda y los datos que llena la vendedora.
import 'package:flutter/material.dart';
import 'api.dart';
import 'theme.dart' show display, moneyInput;

typedef Json = Map<String, dynamic>;

// ponytail: solo Lima y Callao (la misma lista que la web); agregar provincias cuando haya tiendas ahí.
const districts = [
  'Ancón', 'Ate', 'Barranco', 'Bellavista', 'Breña', 'Callao', 'Carabayllo', 'Carmen de la Legua', 'Cercado de Lima', 'Chaclacayo', 'Chorrillos',
  'Cieneguilla', 'Comas', 'El Agustino', 'Independencia', 'Jesús María', 'La Molina', 'La Perla', 'La Punta', 'La Victoria', 'Lince', 'Los Olivos',
  'Lurigancho-Chosica', 'Lurín', 'Magdalena del Mar', 'Mi Perú', 'Miraflores', 'Pachacámac', 'Pucusana', 'Pueblo Libre', 'Puente Piedra',
  'Punta Hermosa', 'Punta Negra', 'Rímac', 'San Bartolo', 'San Borja', 'San Isidro', 'San Juan de Lurigancho', 'San Juan de Miraflores', 'San Luis',
  'San Martín de Porres', 'San Miguel', 'Santa Anita', 'Santa María del Mar', 'Santa Rosa', 'Santiago de Surco', 'Surquillo', 'Ventanilla',
  'Villa El Salvador', 'Villa María del Triunfo',
];

/// Ruta del catálogo; lo vacío no viaja (el servidor no lo acepta).
String productsPath(Map<String, String?> filters) {
  final used = {for (final e in filters.entries) if (e.value != null && e.value!.trim().isNotEmpty) e.key: e.value!.trim()};
  return used.isEmpty ? '/products' : '/products?${Uri(queryParameters: used).query}';
}

Future<List<Json>> fetchCategories() async => ((await api.request('GET', '/categories')) as List).cast<Json>();

Widget districtField(String? value, ValueChanged<String?> onChanged, {String label = 'Distrito', String none = 'Sin indicar'}) => DropdownButtonFormField<String?>(
      initialValue: value,
      isExpanded: true,
      menuMaxHeight: 360,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: null, child: Text(none)),
        for (final d in [...districts, if (value != null && !districts.contains(value)) value]) DropdownMenuItem(value: d, child: Text(d)),
      ],
      onChanged: onChanged,
    );

typedef PlaceAndPrice = ({String? district, String min, String max});

/// Hoja para filtrar por distrito y precio. Devuelve null si se cierra sin tocar nada.
Future<PlaceAndPrice?> showFilterSheet(BuildContext context, PlaceAndPrice current) =>
    showModalBottomSheet<PlaceAndPrice>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _FilterSheet(current));

class _FilterSheet extends StatefulWidget {
  const _FilterSheet(this.current);
  final PlaceAndPrice current;
  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _district = widget.current.district;
  late final _min = TextEditingController(text: widget.current.min), _max = TextEditingController(text: widget.current.max);

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  Widget _price(TextEditingController c, String label) => Expanded(
        child: TextField(controller: c, inputFormatters: moneyInput, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: label)),
      );

  String _number(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.'))?.toString().replaceAll(RegExp(r'\.0$'), '') ?? '';

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Filtrar', style: display(20)),
          const SizedBox(height: 12),
          districtField(_district, (v) => _district = v, none: 'Todos los distritos'),
          const SizedBox(height: 12),
          Row(children: [_price(_min, 'Desde S/'), const SizedBox(width: 12), _price(_max, 'Hasta S/')]),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop<PlaceAndPrice>(context, (district: _district, min: _number(_min), max: _number(_max))), child: const Text('Ver resultados')),
          TextButton(onPressed: () => Navigator.pop<PlaceAndPrice>(context, (district: null, min: '', max: '')), child: const Text('Quitar filtros')),
        ]),
      );
}
