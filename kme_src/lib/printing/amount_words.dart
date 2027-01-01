/// Exact port of kme.py's `amount_to_words` (source ~line 553): BDT
/// amount -> English words, Indian/Bangladeshi numbering (Crore/Lakh/
/// Thousand), "Taka ... Paisa ... Only".
String amountToWords(double amount) {
  if (amount < 0) return 'Minus ${amountToWords(amount.abs())}';

  const ones = [
    '', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine',
    'Ten', 'Eleven', 'Twelve', 'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen',
    'Seventeen', 'Eighteen', 'Nineteen',
  ];
  const tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];

  String belowThousand(int n) {
    final res = <String>[];
    if (n >= 100) {
      res.add('${ones[n ~/ 100]} Hundred');
      n %= 100;
    }
    if (n >= 20) {
      res.add(tens[n ~/ 10]);
      n %= 10;
    }
    if (n > 0) res.add(ones[n]);
    return res.join(' ');
  }

  var taka = amount.truncate();
  final paisa = ((amount - taka) * 100).round();
  if (taka == 0 && paisa == 0) return 'Zero Taka Only';

  final parts = <String>[];
  final crore = taka ~/ 10000000;
  taka %= 10000000;
  final lakh = taka ~/ 100000;
  taka %= 100000;
  final thousand = taka ~/ 1000;
  taka %= 1000;
  final remainder = taka;

  if (crore > 0) parts.add('${belowThousand(crore)} Crore');
  if (lakh > 0) parts.add('${belowThousand(lakh)} Lakh');
  if (thousand > 0) parts.add('${belowThousand(thousand)} Thousand');
  if (remainder > 0) parts.add(belowThousand(remainder));

  var takaText = parts.join(' ').trim();
  takaText = takaText.isNotEmpty ? '$takaText Taka' : 'Zero Taka';

  if (paisa > 0) {
    final paisaText = '${belowThousand(paisa)} Paisa';
    return '$takaText and $paisaText Only';
  }
  return '$takaText Only';
}
