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
