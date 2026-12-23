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

/// Registro detectado por el agente de ráfaga (editable antes de guardar).
class AgentAction {
  const AgentAction({
    required this.type,
    required this.name,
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

  factory AgentAction.fromJson(Map<String, dynamic> json) {
    final payload = json['payload'] is Map
        ? Map<String, dynamic>.from(json['payload'] as Map)
        : <String, dynamic>{};
    double? numero(String clave) => (payload[clave] as num?)?.toDouble();
    String? texto(String clave) {
      final valor = (payload[clave] ?? '').toString().trim();
      return valor.isEmpty ? null : valor;
    }

    return AgentAction(
      type: (json['type'] ?? 'create_product').toString(),
      name: (payload['name'] ?? payload['tag_id'] ?? '').toString(),
      quantity: numero('quantity') ?? 1,
      price: numero('price'),
      unit: (payload['unit'] ?? 'pza').toString(),
      category: texto('category'),
      notes: texto('notes'),
      species: texto('species'),
      breed: texto('breed'),
      sex: texto('sex'),
      weightKg: numero('weight_kg'),
      missingFields: ((json['missing_fields'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }

  AgentAction copyWith({
    String? name,
    double? quantity,
    double? price,
    bool limpiarPrecio = false,
    List<String>? missingFields,
  }) {
    return AgentAction(
      type: type,
      name: name ?? this.name,
      quantity: quantity ?? this.quantity,
      price: limpiarPrecio ? null : (price ?? this.price),
      unit: unit,
      category: category,
      notes: notes,
      species: species,
      breed: breed,
      sex: sex,
      weightKg: weightKg,
      missingFields: missingFields ?? this.missingFields,
    );
  }

  Map<String, dynamic> toJson() => {
    'type': type,
    'payload': {
      'name': name,
      'quantity': quantity,
      'price': price,
      'unit': unit,
      'category': category,
      'notes': notes,
      'species': species,
      'breed': breed,
      'sex': sex,
      'weight_kg': weightKg,
    },
    'missing_fields': missingFields,
  };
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
