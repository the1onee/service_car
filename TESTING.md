# مخطط الاختبارات الكامل — منظومة barrr

## النطاق

ثلاث طبقات قابلة للاختبار (بدون Cloud Functions وبدون مسار رمز التحقق OTP):

- تطبيق Flutter: [`barrr/`](./)
- لوحة الإدارة React: [`../barrr-admin/`](../barrr-admin/)
- خادم Express (FCM / إشعارات): [`../barrr-admin/server/`](../barrr-admin/server/)

> **مستبعد من هذا المخطط:** Cloud Functions، ومسارات OTP / رمز التحقق / WhatsApp للتحقق، وPlaywright E2E كامل.

---

## 1) هرم الاختبارات

```mermaid
flowchart TB
  subgraph L4 [L4_CI]
    CI[GitHub_Actions]
  end
  subgraph L3 [L3_Contracts]
    ContractApi[ApiConfig_base_paths]
    ContractPhone[phone_parity]
  end
  subgraph L2 [L2_Integration]
    ExpressApi[Express_supertest_mocks]
    RulesSmoke[Firestore_rules_smoke]
    RulesEmu[Firestore_rules_emulator_CI]
  end
  subgraph L1 [L1_Widget_UI]
    FlutterWidget[AuthGate_RoleHome]
    AdminUnit[Admin_Vitest]
  end
  subgraph L0 [L0_Pure_Unit]
    FlutterUnit[phone_geo_catalog_job_wallet]
    ServerUnit[phone_audienceRoles]
  end
  L4 --> L3 --> L2 --> L1 --> L0
```

| الطبقة | الحالة |
|--------|--------|
| L0–L1 | مغطاة محلياً (Flutter + Vitest + node:test) |
| L2 | Express mocks + rules smoke؛ emulator في CI (يتطلب Java) |
| L3–L4 | عقود هاتف/API + [`.github/workflows/test.yml`](.github/workflows/test.yml) |

---

## 2) خريطة الطبقات والمكوّنات

```mermaid
flowchart LR
  subgraph Client [Flutter_App]
    AuthUI[auth]
    Roles[roles_homes]
    JobsUI[jobs_orders]
    WalletUI[wallets]
  end
  subgraph AdminUI [Admin_React]
    AdminAuth[RequireAdmin]
    Pages[orders_users_payments]
  end
  subgraph Express [Express_Server]
    Health[health]
    FCM[notifications_FCM]
  end
  subgraph Data [Firebase]
    FS[(Firestore)]
    FA[(Auth)]
  end
  Client --> Data
  Client --> Express
  AdminUI --> Data
  AdminUI --> Express
  Express --> Data
```

---

## 3) التدفقات الحرجة

### أ) المصادقة (بدون OTP)

- `AuthGate` → ملف بلا هاتف → `AddPhoneScreen` → ملف مكتمل → `RoleHome`
- اختبارات: [`test/auth_gate_test.dart`](./test/auth_gate_test.dart)، [`test/role_home_test.dart`](./test/role_home_test.dart)

### ب) دورة الطلب

- حالات/أنواع/فاتورة: [`test/job_logic_test.dart`](./test/job_logic_test.dart)
- مطابقة جغرافية: [`test/geo_test.dart`](./test/geo_test.dart)

### ج) المحفظة

- [`test/wallet_logic_test.dart`](./test/wallet_logic_test.dart)
- Admin: [`../barrr-admin/src/lib/adminWallet.test.ts`](../barrr-admin/src/lib/adminWallet.test.ts)

### د) الإشعارات / Express

- [`../barrr-admin/server/api.test.js`](../barrr-admin/server/api.test.js) — health، send، test مع mocks عبر `createApp`
- منطق رسائل الطلبات: [`../barrr-admin/server/job_notify.js`](../barrr-admin/server/job_notify.js) + [`job_notify.test.js`](../barrr-admin/server/job_notify.test.js)
- الإرسال الفعلي عبر [`watchers.js`](../barrr-admin/server/watchers.js) (يتطلب تشغيل السيرفر + `fcmToken`)

**مصفوفة إشعارات الطلبات**

| الحدث | المشغّل | المستلم |
|-------|---------|---------|
| طلب جديد للمزوّد | إضافة `jobOffers` بحالة `pending`، مرة واحدة لكل فني وطلب | المزوّد المعروض عليه |
| عرض يُختار | أول انتقال إلى `quoted` أو `comparing` فقط | العميل |
| فني في الطريق | أي انتقال إلى `enRoute` | العميل فقط |
| سعر نهائي | `finalQuote` | العميل |
| العميل وافق على السعر | `inProgress` | الفني |
| إلغاء / لا فني | `cancelled` / `noTechnician` | الطرفان / العميل |
| وصل الفني، انتهت المهمة، تعيين الفني بعد قبوله | — | لا إشعار |

### هـ) قواعد Firestore

- دخان: [`rules-test/rules.smoke.test.js`](./rules-test/rules.smoke.test.js)
- Emulator: [`rules-test/rules.test.js`](./rules-test/rules.test.js) (CI + محلياً إن وُجد Java)

---

## 4) الموجود اليوم

| الملف / المسار | النوع |
|----------------|-------|
| `test/widget_test.dart` | كتالوج / نماذج |
| `test/api_config_test.dart` | ApiConfig |
| `test/orders_screen_test.dart` | فلاتر طلبات |
| `test/geo_test.dart` | geo |
| `test/phone_test.dart` | هاتف |
| `test/job_logic_test.dart` | منطق الطلب |
| `test/wallet_logic_test.dart` | محفظة |
| `test/auth_gate_test.dart` | AuthGate widget |
| `test/role_home_test.dart` | RoleHome widget |
| `test/support/test_app_scope.dart` | مساعد اختبار |
| `../barrr-admin/server/phone_fcm.test.js` | هاتف + audience |
| `../barrr-admin/server/api.test.js` | Express HTTP mocks |
| `../barrr-admin/server/job_notify.test.js` | رسائل انتقال حالة الطلب |
| `../barrr-admin/src/lib/*.test.ts` | Vitest Admin |
| `rules-test/` | قواعد Firestore |
| [`.github/workflows/test.yml`](.github/workflows/test.yml) | CI (Flutter + rules؛ الأدمن في `barrr-admin/.github`) |

### فجوات اختيارية لاحقة

1. Playwright E2E للوحة الإدارة (يتطلب سيرفرات حية)
2. تكامل JobRepository ضد Firestore Emulator
3. تشغيل `rules-test` emulator محلياً (يتطلب Java)

---

## 5) أوامر التشغيل

```bash
# Flutter
cd barrr && flutter test
# أو: C:\Users\GWY-6\flutter\bin\flutter.bat test

# Express
cd barrr-admin/server && npm test

# Admin Vitest
cd barrr-admin && npm test

# قواعد (دخان — بدون Java)
cd barrr/rules-test && npm test

# قواعد (Emulator — يتطلب Java + firebase-tools)
cd barrr && npx firebase-tools emulators:exec --only firestore --project demo-barrr "node --test rules-test/rules.test.js"
```

---

## 6) قبول دورة الطلب على Android وiOS

استخدم نسختي `staging` وحسابات العميل والمزوّد التجريبية فقط. طابق
`firebaseProjectId` مع `car-services-iraq-staging` في `/api/health` وتأكد أن بيئة
الاختبار تشغّل إصدار السيرفر المراد التحقق منه، لا إصداراً أقدم.

1. افتح نسختين على أجهزة/محاكيات، واحدة للعميل والأخرى لمزوّد مؤهّل. للتجربة مع ورشة
   قطع، احفظ نطاق سنوات يشمل سيارة الطلب وعنواناً ضمن 120 كم من نقطة التوصيل.
2. أنشئ طلباً. تحقّق من ظهور عرض واحد لكل مزوّد رغم وصول طلب التوزيع من التطبيق
   والمراقب، ومن وصول إشعار جديد عند إعادة إرسال تنشئ عرضاً جديداً.
3. ألغِ طلباً آخر أثناء البحث. تحقّق من بقائه ملغى وعدم إعادته إلى الانتظار.
4. اترك طلباً بلا عرض ثلاث دقائق والشاشة مفتوحة. تحقّق من تغيّر النص دون إعادة فتحها،
   ومن اختفاء الانتظار عند وصول العرض أو إلغاء الطلب.
5. أكمل طلباً تجريبياً آخر: إرسال عرض، اختيار العميل، إكمال الخدمة وتحقق الطرفين
   من الحالة النهائية. كرّر على Android وiOS. شغّل اختبار iOS من جهاز macOS أو
   نسخة اختبار موقّعة؛ نجاح اختبار Android لا يغطي iOS.

ولاختبار التوزيع الفعلي دون الاتصال ببيئة بعيدة، شغّل محاكي Firestore المحلي. في
`barrr-admin/server` نفّذ:

```powershell
$env:FIRESTORE_EMULATOR_HOST='127.0.0.1:8080'
node --test dispatch.test.js
```

## 7) ملخص المستبعد

| المستبعد | السبب |
|----------|--------|
| Cloud Functions | أُزيلت من التطبيق و`firebase.json`؛ المنطق على التطبيق + Express |
| OTP / WhatsApp verify | خارج نطاق اختبارات الوحدة الحالية |
| Playwright E2E | اختياري لاحق — هش ويحتاج بيئة تشغيل كاملة |
