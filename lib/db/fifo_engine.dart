/// FIFO inventory layers reconstructed from the immutable stock movement ledger.
/// Positive movements add layers; negative movements consume the oldest layer.
class FifoLayer {
  double qty;
  final double unitCost;
  final bool costKnown;

  FifoLayer(this.qty, this.unitCost, this.costKnown);
}

class FifoCostResult {
  final double cost;
  final double uncostedQty;
  const FifoCostResult(this.cost, this.uncostedQty);
}

class FifoInventory {
  FifoInventory._(this._layers);
  final List<FifoLayer> _layers;

  factory FifoInventory.fromMovements(
    List<Map<String, Object?>> movements, {
    double fallbackAdjustmentCost = 0,
  }) {
    final sorted = [...movements]..sort((a, b) {
      final date = '${a['date'] ?? ''}'.compareTo('${b['date'] ?? ''}');
      if (date != 0) return date;
      final created = ((a['created_at'] as num?) ?? 0).compareTo((b['created_at'] as num?) ?? 0);
      if (created != 0) return created;
      return '${a['id'] ?? ''}'.compareTo('${b['id'] ?? ''}');
    });
    final layers = <FifoLayer>[];
    var outstandingNegativeQty = 0.0;
    for (final move in sorted) {
      final qty = ((move['qty'] as num?) ?? 0).toDouble();
      if (!qty.isFinite || qty.abs() < 0.0000001) continue;
      if (qty > 0) {
        final kind = '${move['kind'] ?? ''}';
        var cost = ((move['cost'] as num?) ?? 0).toDouble();
        var known = cost.isFinite && cost > 0;
        // Manual positive adjustments have no purchase invoice. Use current product
        // cost as an estimate when available, but keep the quantity flagged uncosted.
        if (!known && kind == 'adjust' && fallbackAdjustmentCost.isFinite && fallbackAdjustmentCost > 0) {
          cost = fallbackAdjustmentCost;
        }
        var incoming = qty;
        if (outstandingNegativeQty > 0) {
          final clear = incoming < outstandingNegativeQty ? incoming : outstandingNegativeQty;
          incoming -= clear;
          outstandingNegativeQty -= clear;
        }
        if (incoming > 0.0000001) layers.add(FifoLayer(incoming, cost.isFinite && cost > 0 ? cost : 0, known));
      } else {
        outstandingNegativeQty += _consumeFrom(layers, -qty);
      }
    }
    return FifoInventory._(layers);
  }

  double get availableQty => _layers.fold(0, (sum, layer) => sum + layer.qty);

  FifoCostResult consume(double requestedQty) {
    if (!requestedQty.isFinite || requestedQty < 0) {
      throw ArgumentError('FIFO quantity must be a non-negative finite number');
    }
    var remaining = requestedQty;
    var cost = 0.0;
    var uncosted = 0.0;
    for (final layer in _layers) {
      if (remaining <= 0.0000001) break;
      if (layer.qty <= 0.0000001) continue;
      final take = remaining < layer.qty ? remaining : layer.qty;
      cost += take * layer.unitCost;
      if (!layer.costKnown) uncosted += take;
      layer.qty -= take;
      remaining -= take;
    }
    if (remaining > 0.0001) {
      throw StateError('FIFO ledger has insufficient layers: missing $remaining units');
    }
    return FifoCostResult(cost, uncosted);
  }

  static double _consumeFrom(List<FifoLayer> layers, double qty) {
    var remaining = qty;
    for (final layer in layers) {
      if (remaining <= 0.0000001) break;
      if (layer.qty <= 0.0000001) continue;
      final take = remaining < layer.qty ? remaining : layer.qty;
      layer.qty -= take;
      remaining -= take;
    }
    // A historical stock deficit is carried forward and consumes the next
    // incoming quantity before that quantity becomes an available FIFO layer.
    return remaining;
  }
}
