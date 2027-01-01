# KME POS সম্পূর্ণ বাংলা ইউজার গাইড (v7.60)

মেনুর নাম সফটওয়্যারে যেমন আছে তেমনই লেখা। বাম পাশের মেনু থেকে বিষয় বেছে নিন, অথবা উপরের ঘরে শব্দ লিখে খুঁজুন।
চিহ্ন: → মানে "তারপর", 🔒 মানে Admin password লাগে।

## 1. শুরু করা (প্রথম দিন)

### 1.1 সফটওয়্যার চালু
1. Desktop-এর KME POS icon-এ double-click করুন।
2. প্রথমবার হলে License Key চাইবে → Machine ID কপি করে সরবরাহকারীকে দিন → Key বসিয়ে Activate করুন।
3. Admin password সেট করতে বললে সেট করুন। এই password কোথাও লিখে নিরাপদে রাখুন।
4. মূল Sales screen খুলবে। মোবাইলে backup দরকার হলে Settings → Backup / Restore / Email → Backup Now চাপুন; Export করে pen drive/Drive/E-mail-এ রাখুন।

### 1.2 প্রথম দিনে যে ক্রমে সাজাবেন
1. Settings → Settings → Company Info: দোকানের নাম, ঠিকানা, মোবাইল, invoice-এর footer ও শর্ত লিখে Save Settings 🔒।
2. Settings → Shop Logo: Upload করুন।
3. Accounts → VAT / TAX → Tax Settings: আপনার VAT election বেছে Save Tax Settings। VAT registered না হলে NONE।
4. Tools → Users: কর্মচারীদের user বানান।
5. পণ্য ঢোকান (অধ্যায় 4), অথবা Stock → Total Stock → Bulk Import (Excel)।
6. পুরনো হিসাব থাকলে: Accounts → Cash & Bank → Opening Balance, কাস্টমার ও ভেন্ডরের পুরনো বাকি।
7. Demo পণ্য থাকলে: Stock → Total Stock → Clear Demo/Stock 🔒 (আগে backup)।

### 1.3 বাম মেনু ও শর্টকাট
- মেনুর নামে click করলে ভেতরের sub-menu খোলে।
- Ctrl+K: যেকোনো screen-এর নাম লিখে খুলুন। F12: Checkout। F11: Full screen। F2: পণ্য search। F4: discount ঘর। F9: বিল Hold। F10: Hold করা বিল ফেরত। Ctrl + / Ctrl −: checkout-এর লেখা বড়/ছোট।
- যেকোনো তালিকার সারিতে right-click → Warranty বা source record।
- Settings → আলো / অন্ধকার থিম: রং বদলান (software আবার চালু করলে কার্যকর)।

## 2. বিক্রি (Sales screen ও Checkout)

### 2.1 কার্টে পণ্য তোলা
1. Sales screen-এ "Stock Sell POS" select আছে কিনা দেখুন।
2. তিনভাবে পণ্য তোলা যায়: (ক) barcode scan করুন — সাথে সাথে কার্টে যায়; (খ) Search ঘরে নাম/কোড লিখুন → Item বেছে Enter; (গ) Serial/SN ঘরে serial দিন।
3. Qty ঠিক করে Add to Cart। একই barcode আবার scan করলে পরিমাণ 1 বাড়ে।
4. ভুল হলে সারি select → Remove। সব বাদ দিতে Clear Cart।
5. নিচে SUBTOTAL দেখাবে।

### 2.2 Checkout (F12)
1. F12 চাপুন বা বাম মেনুর Checkout।
2. VAT / TAX: "সহ" হলে দামের ভেতরের VAT হিসাবে ওঠে; "ছাড়া" হলে বিলে VAT ওঠে না।
3. Customer Name ও Mobile Number লিখুন। বাকি রাখতে হলে নাম/মোবাইল বাধ্যতামূলক। পুরনো কাস্টমার হলে তার আগের বাকি নিচের তালিকায় আসবে; আদায় করতে চাইলে সেই বিল টিক দিন।
4. Discount: টাকা বা % বেছে লিখুন। Member হলে Member/Mobile লিখে Search → discount নিজে বসে।
5. Payment Method 1 ও Amount 1: কত টাকা কোন মাধ্যমে পেলেন। দুই মাধ্যমে হলে Split Method 2 ও Amount 2।
6. পুরো টাকা না পেলে যতটা পেলেন ততটা লিখুন → নিচে Due Amount দেখাবে।
7. নগদ বেশি দিলে Tendered-এ লিখুন → Change Return দেখাবে।
8. Store Credit থাকলে Redeem Store Credit-এ লিখুন। Point থাকলে "Point ব্যবহার" চাপুন।
9. WhatsApp invoice: পাঠাবে না / A4 / Thermal বেছে নিন।
10. Confirm & Save চাপুন।

### 2.3 Save করার পর কী হয়
- Invoice নম্বর তৈরি হয় (INV-তারিখ-ক্রমিক), stock কমে, টাকা cash/bank-এ ওঠে, বাকি থাকলে কাস্টমারের নামে ওঠে, warranty record ও (চালু থাকলে) point তৈরি হয়।
- Invoice preview খোলে: A4 বা Thermal বেছে Direct Print, Save PDF, বা WhatsApp।
- Invoice ছাড়াও Challan, Money Receipt, Mushak 6.3 ওখান থেকেই ছাপা যায়।

### 2.4 উদাহরণ
পণ্য A 2টি × 215 = 430। Discount 30 → বিল 400। কাস্টমার 100 দিল → Amount 1 = 100 → Due 300। Save করলে: stock 2 কমবে, cash +100, কাস্টমারের বাকি +300, VAT (7.5% দামের ভেতরে) = 27.91।

## 3. বিক্রি ফেরত (Sales → Sales Return)
1. Invoice/Barcode/Phone লিখে (বা invoice scan করে) Load Invoice।
2. যে পণ্য ফেরত সেই সারি select → Selected return qty লিখুন → Restock (SELLABLE বা QUARANTINE) → Apply to Selected Line।
3. Refund Mode বেছে নিন: Cash/Bank/bKash... Refund (টাকা ফেরত); Adjust Against Customer Due (বাকি থেকে কাটা); Store Credit / Wallet (পরে কিনতে পারবে; বিলে নাম বা মোবাইল থাকতে হবে)।
4. Process Return & Save।
5. ফল: stock ফেরে, VAT ও বিক্রি কমে, টাকা বা বাকি সেই অনুযায়ী বদলায়, serial আবার বিক্রিযোগ্য হয়, warranty বাতিল হয়।

## 4. পণ্য ও Stock

### 4.1 নতুন পণ্য (Sales screen-এর উপরের অংশ)
1. Code (অনন্য), Barcode (পণ্যের গায়ের code scan করুন, বা Auto), Name, UOM, Buy (ক্রয় দাম), Sell (বিক্রয় দাম), Stock।
2. Save Item 🔒। Stock 0-এর বেশি দিলে vendor ও কত টাকা দিলেন জানতে চাইবে (এটি ক্রয় হিসেবে ওঠে)।
3. বেশি পণ্য একসাথে: Stock → Total Stock → Download Template → Excel পূরণ → Bulk Import।

### 4.2 Stock → Total Stock
- Search করে পণ্য খুঁজুন; scan করলেও পণ্য select হয়।
- পুরনো পণ্যে stock যোগ: Code, Add Qty, Buy Rate, Sell Rate, Vendor, Paid Now, Method → Update Stock & Prices 🔒।
- Edit Listed Item 🔒: নাম, দাম, warranty মাস বদলান। Delete Selected 🔒: যার বিক্রির ইতিহাস নেই শুধু সেটি মোছা যায়।
- Expiry Status, Product Warranty, GRN-wise Payment, Export PDF বাটনও এখানে।

### 4.3 Stock → Low Stock
Alert limit লিখে Save limit → ওই সংখ্যা বা কম থাকা পণ্য দেখায়। Print/PDF/Excel করা যায়।

### 4.4 Stock → Warehouses (একাধিক গুদাম)
1. নতুন গুদাম → নাম দিন।
2. Product (নাম লিখুন বা scan), Qty, From, To বেছে Transfer।
3. মোট stock বদলায় না। শুধু Main (দোকান)-এর মাল বিক্রি করা যায়; গুদামের মাল আগে Main-এ আনতে হবে।

### 4.5 Barcode label
মূল screen-এর Pack Barcodes: এক পণ্যের একাধিক barcode। Labels: sticker ছাপা।

## 5. ক্রয় (Purchase)

### 5.1 GRN Purchase (নতুন ক্রয়)
1. Vendor (নাম সবসময় একই বানানে), phone, Invoice no, Challan no, GRN date।
2. VAT / TAX: সহ বা ছাড়া।
3. প্রতিটি পণ্য: Item, Qty, Rate (ক্রয় দাম), Bonus (ফ্রি পেলে), Expiry, Warranty(m), Serials (কমা দিয়ে, বা পরপর scan) → Add item।
4. Discount/Rebate, Paid now (আজ কত দিলেন), Method।
5. Save GRN & Update Stock।
ফল: stock বাড়ে, পণ্যের গড় খরচ = (Qty × Rate) ÷ (Qty + Bonus), বাকি টাকা ভেন্ডরের পাওনা হয়, warranty মাস সংরক্ষিত হয়।

### 5.2 GRN Register
তারিখ/অবস্থা দিয়ে খুঁজুন। View Items/Print, Print GRN, Payment against GRN। Delete GRN 🔒: মাল বিক্রি হয়ে গেলে মোছা যায় না।

### 5.3 ভেন্ডরের টাকা দেওয়া
GRN Register → Payment against GRN → GRN select (বা Select All; পুরনো আগে শোধ হয়) → amount, method, তারিখ → Save Payment।

### 5.4 Vendor Ledger
ভেন্ডর যোগ/সম্পাদনা, তার ক্রয় ও পরিশোধের খতিয়ান, Pay Unlinked Due (পুরনো বাকি), Print Ledger, Merge Dup (একই ভেন্ডর দুই নামে থাকলে)।

## 6. কাস্টমার

### 6.1 Clients
Add/Edit/Delete Client, Excel import, PDF। বাকি থাকা কাস্টমার মোছা যায় না।

### 6.2 Customer Due (বাকি আদায়)
1. তালিকা থেকে কাস্টমার select (বা নাম/মোবাইল লিখুন)।
2. প্রতি সারিতে: Bill Total, Paid at Sale, Due at Sale, Collected Later, Live Due, Total Received।
3. Collect (BDT) টাকা, Due Discount (মাফ করলে), Method, Mode: Partial (পুরনো বিল আগে) / All Together / Invoice-wise Select।
4. Collect & Save → money receipt ছাপা যায়।
5. Invoice-wise বিস্তারিত: বিল ধরে ধরে হিসাব।
উদাহরণ: বাকি 1000, আদায় 300 → Live Due 700, cash +300।

### 6.3 Members
Plan (Bronze 2%, Silver 5%, Gold 10%) → কাস্টমারের মোবাইল দিয়ে member করুন, মেয়াদ দিন। Checkout-এ মোবাইল দিলে discount পাবে। Extend, Activate/Deactivate করা যায়।

### 6.4 Loyalty Points
1. Point চালু টিক দিন → প্রতি 100 টাকায় কত point, 1 point = কত টাকা, কমপক্ষে কত point হলে খরচ → Save।
2. মোবাইল দেওয়া বিক্রিতে point জমে। Checkout-এ "Point ব্যবহার" চাপলে discount হিসেবে কাটে। ফেরত হলে point ফেরে।
3. কাস্টমার select করলে তার history দেখায়।

### 6.5 WhatsApp & Contacts
- সব কাস্টমার ও member-এর মোবাইল নিজে থেকে জমে।
- নিচের ঘরে message লিখুন ({name} লিখলে নাম বসে) → জন select (Ctrl/Shift দিয়ে অনেক) → Direct / Common / Promotional।
- Promotional শুধু যাদের "Promo সম্মতি" দেওয়া আছে।
- Log: কী গেল, কী গেল না। Failed invoice: আবার পাঠান।

### 6.6 SMS
1. Gateway Settings: আপনার SMS কোম্পানির URL ({key} {to} {message} {sender} সহ), API key → SMS চালু → Save।
2. পাঠান ট্যাব: কাকে (এক নম্বর / বাকি আছে সবাই / সম্মতি দেওয়া সবাই), message ({name}, {due}) → SMS পাঠান।
3. Log ট্যাবে SENT / FAILED।

## 7. হিসাব (Accounts)

### 7.1 Cash & Bank
- উপরে প্রতিটি মাধ্যমের (Cash, Bank, bKash, Nagad, Rocket, Card, Cheque) বর্তমান টাকা।
- টাকা স্থানান্তর: From, To, Amount, Note → Transfer Funds (যেমন cash থেকে bank-এ জমা)।
- নিচে প্রতিটি লেনদেনের statement; তারিখ দিয়ে দেখুন, A4 Print/PDF।
- Opening Balance: software শুরুর দিন কোন খাতে কত ছিল।

### 7.2 Expense (খরচ)
1. New → Date, Category, Payee, Ref, Base Amount, VAT/Tax (থাকলে), Payment মাধ্যম।
2. Status: Paid (দিয়ে দিয়েছি), Due (দিইনি), Partial (কিছু দিয়েছি → Paid Amount)।
3. Save Voucher।
4. বাকি খরচ পরে দিলে: সারি select → Pay Due।
5. ভুল হলে Void 🔒 (হিসাব থেকে বাদ যায়, রেকর্ড থাকে)।
ফল: পুরো খরচ লাভ থেকে বাদ যায়; যা দেননি তা "Expense Payable" থাকে; টাকা কমে শুধু পরিশোধের সময়।

### 7.3 VAT / TAX
- Tax Settings: VAT election (TRADER75 / STANDARD15 / TURNOVER4 / NONE), BIN, rate।
- Reconcile / Return: Period বেছে Prepare → অঙ্ক দেখুন → POST reconciliation। ভুল হলে UNPOST।
- Cash Count: নোট গুনে লিখুন → Open/Close count → পার্থক্য দেখায়।
- Due Aging: কত দিনের পুরনো বাকি। FX: বিদেশি মুদ্রার লাভ-ক্ষতি।
- Collected vs Shadow VAT: "VAT ছাড়া" বিলে কত VAT হতো।
- VAT-এর হার আইন অনুযায়ী ঠিক কিনা আপনার VAT consultant দিয়ে যাচাই করুন।

### 7.4 VAT Payment
NBR-এ টাকা জমা দিলে: Date, Tax period, Amount, Method, Challan no → Save Payment।

### 7.5 Ledger / Audit
সব লেনদেনের তালিকা; তারিখ/নাম দিয়ে খুঁজুন; Print, PDF, Excel।

## 8. দিন শেষ (Day Close)
উপরের মেনু Report → Day Close / Cash → EOD Close Wizard।
1. ধাপ 1: আজকের খরচ ঢোকান, বা "আজ কোনো খরচ নেই"।
2. ধাপ 2: প্রতিটি মাধ্যমে হাতে/অ্যাপে আসল কত আছে লিখুন → পার্থক্য দেখায়।
3. ধাপ 3: Run Checks & Auto-Fix।
4. ধাপ 4: Day Close & Sign-Off।
বন্ধ করা দিনে নতুন লেনদেন হয় না।

## 9. সার্ভিস

### 9.1 New Ticket (মাল মেরামতে নেওয়া)
1. Client name, Phone, Product, Model, Serial → Check Warranty: AMC / Warranty / Paid নিজে ঠিক হয়।
2. সমস্যা, সাথে কী এলো, Technician, Priority, SLA দিন, আনুমানিক খরচ → Save Ticket → job card ছাপুন।

### 9.2 Service Board
- কার্ড: Received → Diagnosis → Waiting → Ready → Delivered।
- Ticket খুলুন: diagnosis লিখুন; Add Part (stock থেকে কাটে); Send Estimate; Client Approved; Mark Ready।
- Deliver & Bill: Service charge, Paid amount, Method → Confirm Delivery → gate pass ও service invoice।
ফল: আয় ও পার্টসের খরচ delivery-র দিন ওঠে। বিল 0 (warranty) হলেও পার্টসের খরচ ওঠে।

### 9.3 Service / AMC Collection
- Service বাকি: ticket select → amount → Method → টাকা গ্রহণ।
- AMC: চুক্তি select → amount → টাকা গ্রহণ। "পুরনো AMC জমা হিসাবে তুলুন": আগে জমা নেওয়া টাকা হিসাবে আনতে (দুইবার যেন না হয়)।

### 9.4 AMC Contract
Client, Product, Serial, Start, End, Frequency, Total visits, Contract amount, Paid ও কিসে পেলেন → Save Contract → visit-এর তারিখ নিজে তৈরি হয়। Visit হলে Service Board → AMC Calendar → Mark Visit Done।

### 9.5 Warranty
- কেনার সময় GRN-এ বা পণ্যে warranty মাস দিলে বিক্রির দিন থেকে warranty শুরু হয় (নীতি বদলে ক্রয়ের তারিখ থেকেও করা যায়)।
- Warranty: serial, invoice, মোবাইল দিয়ে খুঁজুন → double-click → বিক্রি, ক্রয়, ভেন্ডর, service history; Invoice, New service ticket, Edit dates 🔒।
- Warranty Expiring: শিগগির শেষ হবে এমন। S/N History: serial যোগ/বদল। Warranty Policy: নিয়ম ও সূত্র।

### 9.6 Service Reports
Service Summary, Warranty vs Paid, AMC & Maintenance, Spare Parts Usage, Technician Performance, Client Service History।

## 10. ডাইরেক্ট সেল (Direct Sell)
যে মাল নিজের stock থেকে নয় (বাইরে থেকে এনে সরাসরি দেওয়া)। Reconciliation না করা পর্যন্ত মূল stock, হিসাব বা রিপোর্টে আসে না।

1. Sales screen-এ "Direct Sell POS" select → পণ্য কার্টে → Checkout → Save।
2. DS Bills: সব DS বিল, Cancel 🔒, Client Statement।
3. DS Collection: বিল select → পরিমাণ, চ্যানেল → Save Collection।
4. DS Return: বিল খুঁজে ফেরত পরিমাণ, রিফান্ড চ্যানেল, মাল কোথায় গেল (ভেন্ডরকে ফেরত / মূল স্টকে / নষ্ট) → Save Return।
5. DS Advance: অগ্রিম টাকা; পরে Apply to Bill। DS Expense: DS-এর খরচ।
6. DS Reconciliation 🔒: মাস বা বছর বেছে → Actual Cost, ভেন্ডর, খরচ, discount, কোন চ্যানেলে কত টাকা → Confirm & Post। একবার post হলে ফেরানো যায় না, তাই আগে ভালো করে দেখুন।
7. DS Summary: post করা হিসাব।

## 11. রিপোর্ট
- Dashboard: আজকের বিক্রি, আদায়, বাকি, খরচ, low stock।
- Sales Charts: Today / 7 / 30 Days / Month / Year; mouse রাখলে টাকা, click করলে রিপোর্ট; PNG ছবি।
- Reports Center ও উপরের Report মেনু: Sales, Sales Return, Collection/Payment, Due Collection, Expense (Category, Payable, Payments), Item wise Profit, Purchase, GRN Register, Stock Valuation, Low Stock, Price History, Daily Income Statement, Profit & Loss, Balance Sheet, Cash & Bank Ledger, Transaction Ledger, Audit Log, Barcode Scan Log, Custom Report Builder।
- প্রতিটি রিপোর্টে: তারিখ বাছুন → Apply → Preview / Print / PDF / Excel।

## 12. টুলস
- Quotations: New Quotation → পণ্য ও দাম → Print; পরে Convert to Invoice।
- Books Doctor: হিসাবের গরমিল খোঁজে।
- Print QA: A4 ও thermal printer পরীক্ষা, thermal প্রস্থ (384/512)।
- Ultra Palette: দ্রুত কমান্ড। Switch User: user বদল। Users: user, role (Admin / Manager / Cashier), কে কোন form দেখবে।

## 13. সেটিংস

### 13.1 Settings
- Company Info: নাম, ঠিকানা, মোবাইল, low-stock limit, invoice footer, শর্ত, logo, scanner।
- License: মোবাইল-এ Tools → License / Renew থেকে Device ID ও নতুন Key দিন। মেয়াদ শেষ হলে পরের চালুতে (এবং অ্যাপ খোলা থাকলে hourly re-check-এ) License/Renew screen আসে; home screen খোলে না। Admin Password: বদল। Master Data: UoM ও DS payment channel।

### 13.2 Health Check
Check চাপুন। সব OK হলে হিসাব ঠিক। ERROR/WARN এলে screenshot সরবরাহকারীকে পাঠান। Safe Repair আগে নিজে backup নেয়।

### 13.3 Barcode Scanner
USB/wireless scanner লাগালেই কাজ করে। পরীক্ষা: ঘরে click করে scan → "স্ক্যানার ঠিকভাবে ধরা পড়েছে"। কাজ না করলে scanner-এ "USB HID Keyboard" ও "Enter suffix" mode; computer-এর keyboard English।

### 13.4 WhatsApp Settings
Manual: chat খুলবে, আপনি Send চাপবেন। Automatic: Meta WhatsApp Business API-র Access token, Phone number ID ও approved template নাম লাগে; message-এর খরচ Meta নেয়।

### 13.5 Shop Logo
Upload (কমপক্ষে 600 pixel চওড়া)। A4-এ আসে, thermal-এ আসে না।

## 14. Backup, Restore ও Email (Android mobile)

### 14.1 কোথায় data থাকে
- Live SQLite database: Android app-private Documents folder-এর `kme_pos.db`।
- Manual backup: একই private Documents folder-এর `kme_backups` folder-এ timestampসহ `.db` file।
- সাধারণত path `/storage/emulated/0/Android/data/<package>/files/` হয়; exact path Backup Now-এর পরে screen-এ দেখা যায়। Android/data folder file manager-এ দেখা নাও যেতে পারে।
- মোবাইলে automatic daily backup বা background email করা হয় না। সপ্তাহে অন্তত একবার Export করে আলাদা জায়গায় রাখুন।

### 14.2 হাতে (Settings → Backup / Restore / Email)
- **Backup Now:** live DB-এর SQLite online snapshot তৈরি হয়; integrity ও required tables verify করে saved file আবার query করে দেখা হয়। আগের backup overwrite হয় না।
- **Export / Email:** latest verified backup Android share sheet-এ খোলে; pen drive, Drive বা email app বেছে file রাখুন।
- **Restore Selected / Restore File 🔒:** saved `.db` অথবা email-এর `.zip` (ভেতরে ঠিক একটি `.db`) বেছে restore করুন। Admin permission লাগবে। আগে separate `pre_restore_...db` safety copy হয়; restored DB open ও read-back test পাশ হলে success দেখায়, তারপর app বন্ধ করে আবার চালু করুন।

### 14.3 Email / share
SMTP password বা app password এই mobile screen-এ সংরক্ষণ করা হয় না। Export/Email চাপলে Android-এর installed mail app/share target বেছে নিন। Backup-এ business data ও license information থাকে; private email/location-এই শেয়ার করুন।

## 15. Software Update (ফাইল থেকে)
1. সরবরাহকারীর দেওয়া Update ZIP pen drive-এ নিন।
2. সব কাজ শেষ করুন, কার্ট খালি করুন।
3. উপরের মেনু → ফাইল থেকে Update… → ZIP select → version মিলিয়ে Yes।
4. POS বন্ধ হবে, কালো window-তে "Update installed" দেখা পর্যন্ত অপেক্ষা করুন।
5. আগের মতো icon থেকে চালু করে একটি বিল ও report মিলিয়ে দেখুন।
সমস্যা হলে recovery folder-এর Rollback_Program.bat (program ফেরে; database বদলায় না)।
কেবল সরবরাহকারীর কাছ থেকে পাওয়া ZIP ব্যবহার করুন।

## 16. সমস্যা হলে
| সমস্যা | করণীয় |
| Scan কাজ করছে না | Settings → Barcode Scanner-এ পরীক্ষা; keyboard English |
| "মাল অন্য গুদামে আছে" | Stock → Warehouses থেকে Main-এ transfer |
| "দিন বন্ধ করা হয়েছে" | ওই দিনে আর entry হয় না; তারিখ ঠিক আছে কিনা দেখুন |
| হিসাব মিলছে না | Settings → Health Check ও Tools → Books Doctor |
| Software ধীর | database-এর আকার ও কোন screen, কত সেকেন্ড — সরবরাহকারীকে জানান |
| Error দেখাচ্ছে | POS folder-এর kme_error.log ফাইল পাঠান |
