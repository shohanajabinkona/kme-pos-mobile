/// Default expense categories, copied verbatim from kme.py's own
/// first-run EOD-preset seed (source ~line 4126-4138, the `_eod_seed`
/// list's category names only -- the `eod_presets` table itself, with
/// its daily/weekly/monthly cadence and required-at-close flags, is
/// the bigger "EOD Close Wizard" feature from the audit's §5 list and
/// is NOT ported here; this is just the category name list every entry
/// in that seed also writes into `expense_categories`).
const List<String> kExpenseCategories = [
  'চা, নাস্তা ও অতিথি আপ্যায়ন',
  'স্টাফ খাবার / লাঞ্চ ভাতা',
  'পরিবহন, ভ্যান ও ডেলিভারি ভাড়া',
  'প্যাকিং, কার্টন, টেপ ও ব্যাগ',
  'প্রিন্টার পেপার, রোল ও স্টেশনারি',
  'বিদ্যুৎ বিল',
  'ইন্টারনেট, ফোন ও কানেক্টিভিটি বিল',
  'দোকান / শোরুম / গোডাউন ভাড়া',
  'স্টাফ বেতন ও বোনাস',
  'মেরামত ও রক্ষণাবেক্ষণ (Repair & AMC)',
  'পরিচ্ছন্নতা ও বিবিধ খরচ',
];
