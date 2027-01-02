/// Port of the desktop's map_product_headers(): finds each column by smart
/// keyword matching, so any sensible heading in the user's Excel file lands
/// in the right field (code, name, uom, prices, stock, warranty, vendor ...).
String normalizeHeader(String h) => h.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

bool _any(String n, List<String> ks) => ks.any(n.contains);

Map<String, int> mapProductHeaders(List<String> headers) {
  final m = <String, int>{};
  for (var i = 0; i < headers.length; i++) {
    final n = normalizeHeader(headers[i]);
    if (_any(n, ['warranty', 'warr', 'guarantee', 'guaranty'])) {
      if (_any(n, ['end', 'expir', 'validupto', 'validto', 'till', 'upto'])) {
        m.putIfAbsent('warranty_end', () => i);
      } else if (_any(n, ['start', 'from', 'date', 'issue', 'begine', 'begin'])) {
        m.putIfAbsent('warranty_start', () => i);
      } else if (_any(n, ['year', 'yr'])) {
        m.putIfAbsent('warranty_years', () => i);
      } else {
        m.putIfAbsent('warranty_months', () => i);
      }
    } else if (_any(n, ['purchasedate', 'buydate', 'grndate', 'stockdate']) ||
        (n.contains('date') && !n.contains('expir') && !n.contains('warranty'))) {
      m.putIfAbsent('purchase_date', () => i);
    } else if (_any(n, ['vendor', 'supplier'])) {
      m.putIfAbsent('vendor', () => i);
    } else if (_any(n, ['paymentmethod', 'paymethod', 'paymode', 'paymentmode', 'cashbank', 'method', 'mode', 'gateway', 'channel'])) {
      m.putIfAbsent('payment_method', () => i);
    } else if (_any(n, ['paid', 'advance']) || (n.contains('payment') && !n.contains('method') && !n.contains('mode'))) {
      m.putIfAbsent('paid_amount', () => i);
    } else if (_any(n, ['code', 'sku']) || const ['id', 'productid', 'itemid'].contains(n)) {
      m.putIfAbsent('code', () => i);
    } else if (_any(n, ['name', 'item', 'product', 'desc', 'title'])) {
      m.putIfAbsent('name', () => i);
    } else if (_any(n, ['uom', 'unit', 'measurement', 'measure'])) {
      m.putIfAbsent('uom', () => i);
    } else if (_any(n, ['sell', 'mrp', 'sales', 'retail', 'rate', 'price']) && !_any(n, ['cost', 'buy', 'purchase'])) {
      m.putIfAbsent('sell_price', () => i);
    } else if (_any(n, ['buy', 'cost', 'purchase'])) {
      m.putIfAbsent('buy_price', () => i);
    } else if (_any(n, ['stock', 'qty', 'quantity', 'inventory', 'count'])) {
      m.putIfAbsent('stock', () => i);
    }
  }
  return m;
}
