import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sistema_tienda_cloud/services/api_service.dart';

void main() {
  test('login reintenta en silencio ante 503 (Render despertando)', () async {
    var llamadas = 0;
    var avisos = 0;
    final client = MockClient((request) async {
      llamadas += 1;
      if (llamadas < 3) {
        return http.Response('{}', 503);
      }
      return http.Response(
        jsonEncode({
          'access_token': 'token-ok',
          'token_type': 'bearer',
          'tienda': 'Mi Tienda',
          'tienda_id': '1',
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiService(client: client);

    final resultado = await api.login(
      username: 'admin',
      password: 'x',
      onColdStart: () => avisos += 1,
    );

    expect(resultado.accessToken, 'token-ok');
    expect(llamadas, 3);
    expect(avisos, 2); // avisó "Conectando..." en cada reintento
  });

  test('login NO reintenta con credenciales inválidas (401)', () async {
    var llamadas = 0;
    final client = MockClient((request) async {
      llamadas += 1;
      return http.Response(
        jsonEncode({'detail': 'Usuario o contraseña incorrectos'}),
        401,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiService(client: client);

    await expectLater(
      api.login(username: 'admin', password: 'mal'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
    );
    expect(llamadas, 1);
  });
}
