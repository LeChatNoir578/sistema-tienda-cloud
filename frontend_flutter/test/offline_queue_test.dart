import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/services/offline_queue.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Test',
      storeId: 'tienda-1',
      businessMode: 'retail',
    );
    await OfflineQueue.instance.limpiar();
  });

  test('Sube pendientes y conserva sólo las que fallaron', () async {
    final enviados = <List<dynamic>>[];
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/sync/batch')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final ops = body['operations'] as List;
        enviados.add(ops);
        return http.Response(
          jsonEncode({
            'results': [
              {
                'client_tx_id': ops[0]['client_tx_id'],
                'type': ops[0]['type'],
                'status': 'ok',
              },
              {
                'client_tx_id': ops[1]['client_tx_id'],
                'type': ops[1]['type'],
                'status': 'duplicate',
              },
              {
                'client_tx_id': ops[2]['client_tx_id'],
                'type': ops[2]['type'],
                'status': 'error',
                'detail': 'producto no encontrado',
              },
            ],
            'ok': 1,
            'duplicates': 1,
            'errors': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    await OfflineQueue.instance.enqueue('create_invoice', {'items': []});
    await OfflineQueue.instance.enqueue('create_debtor', {'name': 'Ana'});
    await OfflineQueue.instance.enqueue('pay_debtor', {
      'debtor_id': 'x',
      'amount': 5,
    });
    expect(OfflineQueue.instance.pendientes.value, 3);

    final restantes = await OfflineQueue.instance.sync(api);

    expect(restantes, 1);
    expect(OfflineQueue.instance.pendientes.value, 1);
    expect(OfflineQueue.instance.operaciones.single['type'], 'pay_debtor');
    expect(enviados.single.length, 3);

    // La fallida queda persistida para el siguiente intento.
    final prefs = await SharedPreferences.getInstance();
    final guardado =
        jsonDecode(prefs.getString('offline_queue_tienda-1_retail')!) as List;
    expect(guardado.length, 1);
    expect(guardado.single['type'], 'pay_debtor');
  });

  test('Si no hay conexión conserva todas las operaciones', () async {
    final client = MockClient(
      (request) async => throw http.ClientException('sin red'),
    );
    final api = ApiService(client: client);

    await OfflineQueue.instance.enqueue('create_invoice', {'items': []});
    await OfflineQueue.instance.enqueue('create_order', {'name': 'X'});

    final restantes = await OfflineQueue.instance.sync(api);

    expect(restantes, 2);
    expect(OfflineQueue.instance.pendientes.value, 2);
  });

  test('Cada operación lleva un client_tx_id único', () async {
    await OfflineQueue.instance.enqueue('create_invoice', {'items': []});
    await OfflineQueue.instance.enqueue('create_invoice', {'items': []});
    final ids = OfflineQueue.instance.operaciones
        .map((op) => op['client_tx_id'])
        .toList();
    expect(ids.toSet().length, 2);
  });
}
