/// Acción que el asistente pide ejecutar.
class AssistantAction {
  const AssistantAction({
    required this.type,
    this.productQuery,
    this.quantity = 1,
    this.unit = 'pz',
    this.newPrice,
    this.sortBy,
    this.category,
    this.notes,
    this.requiresConfirmation = false,
  });

  final String type;
  final String? productQuery;
  final int quantity;
  final String? unit;
  final double? newPrice;
  final String? sortBy;
  final String? category;
  final String? notes;
  final bool requiresConfirmation;

  factory AssistantAction.fromJson(Map<String, dynamic> json) {
    return AssistantAction(
      type: (json['type'] ?? 'unknown').toString(),
      productQuery: json['product_query']?.toString(),
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      unit: json['unit']?.toString(),
      newPrice: (json['new_price'] as num?)?.toDouble(),
      sortBy: json['sort_by']?.toString(),
      category: json['category']?.toString(),
      notes: json['notes']?.toString(),
      requiresConfirmation: json['requires_confirmation'] as bool? ?? false,
    );
  }
}

/// Acción detectada por el agente conversacional (editable antes de guardar).
///
/// Conserva los campos históricos de los registros en ráfaga (`name`,
/// `quantity`, `price`, etc.) y además el `payload` completo para las acciones
/// encadenadas: anaqueles, stock, ventas, fiado, ganado, consultas y cálculo.
class AgentAction {
  const AgentAction({
    required this.type,
    this.name = '',
    this.quantity = 1,
    this.price,
    this.unit = 'pza',
    this.category,
    this.notes,
    this.species,
    this.breed,
    this.sex,
    this.weightKg,
    this.missingFields = const <String>[],
    this.summary = '',
    this.expression,
    this.result,
    this.payload = const <String, dynamic>{},
  });

  final String type;
  final String name;
  final double quantity;
  final double? price;
  final String unit;
  final String? category;
  final String? notes;
  final String? species;
  final String? breed;
  final String? sex;
  final double? weightKg;
  final List<String> missingFields;
  final String summary;
  final String? expression;
  final dynamic result;
  final Map<String, dynamic> payload;

  static double? _numero(dynamic valor) {
    if (valor is num) return valor.toDouble();
    final texto = (valor ?? '').toString().trim().replaceAll(',', '.');
    if (texto.isEmpty) return null;
    return double.tryParse(texto);
  }

  static String? _texto(dynamic valor) {
    final texto = (valor ?? '').toString().trim();
    return texto.isEmpty ? null : texto;
  }

  static dynamic _primerValor(Map<String, dynamic> p, List<String> claves) {
    for (final clave in claves) {
      final valor = p[clave];
      if (valor != null && (valor is! String || valor.trim().isNotEmpty)) {
        return valor;
      }
    }
    return null;
  }

  static String? _primerTexto(Map<String, dynamic> p, List<String> claves) =>
      _texto(_primerValor(p, claves));

  factory AgentAction.fromJson(Map<String, dynamic> json) {
    final payload = json['payload'] is Map
        ? Map<String, dynamic>.from(json['payload'] as Map)
        : <String, dynamic>{};
    final nombre =
        _primerTexto(payload, [
          'name',
          'nombre',
          'product_name',
          'producto',
          'shelf_name',
          'shelf',
          'anaquel',
          'person',
          'customer_name',
          'persona',
          'debtor',
          'cliente',
          'tag_id',
          'arete',
        ]) ??
        '';
    final cantidad =
        _numero(
          _primerValor(payload, ['quantity', 'cantidad', 'qty', 'stock']),
        ) ??
        1;
    final precio = _numero(
      _primerValor(payload, [
        'price',
        'precio',
        'precio_venta',
        'unit_price',
        'new_price',
        'sale_price',
        'amount',
        'monto',
        'total',
        'total_debt',
      ]),
    );
    final expresion =
        _texto(json['expression']) ?? _texto(payload['expression']);

    return AgentAction(
      type: (json['type'] ?? 'create_product').toString(),
      name: nombre,
      quantity: cantidad,
      price: precio,
      unit: (payload['unit'] ?? payload['unit_type'] ?? 'pza').toString(),
      category: _texto(payload['category'] ?? payload['categoria']),
      notes: _texto(
        payload['notes'] ??
            payload['notas'] ??
            payload['specifications'] ??
            payload['especificaciones'],
      ),
      species: _texto(payload['species'] ?? payload['especie']),
      breed: _texto(payload['breed'] ?? payload['raza']),
      sex: _texto(payload['sex'] ?? payload['sexo']),
      weightKg: _numero(
        _primerValor(payload, ['weight_kg', 'peso', 'weight', 'kg']),
      ),
      missingFields: ((json['missing_fields'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      summary: (json['summary'] ?? '').toString(),
      expression: expresion,
      result: json['result'] ?? payload['result'],
      payload: payload,
    );
  }

  AgentAction copyWith({
    String? name,
    double? quantity,
    double? price,
    bool limpiarPrecio = false,
    List<String>? missingFields,
  }) {
    final nuevoPrecio = limpiarPrecio ? null : (price ?? this.price);
    final nuevoPayload = Map<String, dynamic>.from(payload);
    if (name != null) nuevoPayload['name'] = name;
    if (quantity != null) nuevoPayload['quantity'] = quantity;
    if (limpiarPrecio) {
      nuevoPayload['price'] = null;
    } else if (price != null) {
      nuevoPayload['price'] = price;
    }
    return AgentAction(
      type: type,
      name: name ?? this.name,
      quantity: quantity ?? this.quantity,
      price: nuevoPrecio,
      unit: unit,
      category: category,
      notes: notes,
      species: species,
      breed: breed,
      sex: sex,
      weightKg: weightKg,
      missingFields: missingFields ?? this.missingFields,
      summary: summary,
      expression: expression,
      result: result,
      payload: nuevoPayload,
    );
  }

  /// Acción lista para `/voice/agent/confirm`.
  Map<String, dynamic> toJson() {
    final p = Map<String, dynamic>.from(payload);
    if (name.isNotEmpty) p['name'] = name;
    const editables = {
      'create_product',
      'create_menu_item',
      'create_animal',
      'create_livestock',
      'update_stock',
      'create_shelf',
    };
    if (editables.contains(type)) {
      p['quantity'] = quantity;
      p['price'] = price;
      p['unit'] = unit;
      if (category != null) p['category'] = category;
      if (notes != null) p['notes'] = notes;
      if (species != null) p['species'] = species;
      if (breed != null) p['breed'] = breed;
      if (sex != null) p['sex'] = sex;
      if (weightKg != null) p['weight_kg'] = weightKg;
    }
    return {
      'type': type,
      'summary': summary,
      if (expression != null) 'expression': expression,
      if (result != null) 'result': result,
      'payload': p,
      'missing_fields': missingFields,
    };
  }
}

/// Respuesta del agente conversacional (`POST /voice/agent`).
class AgentReply {
  const AgentReply({
    required this.reply,
    this.needsClarification = false,
    this.actions = const <AgentAction>[],
  });

  final String reply;
  final bool needsClarification;
  final List<AgentAction> actions;

  factory AgentReply.fromJson(Map<String, dynamic> json) {
    return AgentReply(
      reply: (json['reply'] ?? '').toString(),
      needsClarification: json['needs_clarification'] as bool? ?? false,
      actions: ((json['actions'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => AgentAction.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    );
  }
}

/// Respuesta del asistente: mensaje corto + acciones.
class AssistantResponse {
  const AssistantResponse({required this.reply, this.actions = const []});

  final String reply;
  final List<AssistantAction> actions;

  factory AssistantResponse.fromJson(Map<String, dynamic> json) {
    return AssistantResponse(
      reply: (json['reply'] ?? '').toString(),
      actions: ((json['actions'] as List?) ?? const [])
          .whereType<Map>()
          .map((a) => AssistantAction.fromJson(Map<String, dynamic>.from(a)))
          .toList(),
    );
  }
}
