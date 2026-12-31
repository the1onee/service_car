# Local Video Studio / استوديو فيديو محلي

Personal **localhost** MVP: pluggable video API providers, SQLite job queue, budget guard, download completed MP4s to disk.

منصة شخصية محلية: مزودو فيديو قابلون للإضافة، طابور مهام SQLite، حارس ميزانية، وتنزيل الفيديوهات المكتملة محليًا.

---

## English — Run locally

```bash
cd local-studio
npm install
npm run dev -- -H 127.0.0.1 -p 3000
```

Open [http://127.0.0.1:3000](http://127.0.0.1:3000).

### Add an API key

1. Go to **Providers**.
2. Click a template: **Generic HTTP** or **HappyWan**.
3. Set **Base URL** (HappyWan: `https://{WorkspaceId}.{region}.maas.aliyuncs.com`).
4. Paste the API key — it is stored **only in local SQLite on the server** and never returned in full to the browser.
5. Set default **model id** (e.g. `happywan`).
6. Save, then generate from the home page.

### Add a provider (plugin)

Adapters implement: `name`, `base URL`, auth header style, `createJob`, `pollJob`, result/download URL.

| Adapter | Role |
| --- | --- |
| `generic` | OpenAPI/HTTP-ish stub: customize create/poll paths + auth |
| `happywan` | Alibaba Model Studio async `video-synthesis` + `GET /tasks/{task_id}` |

Code: `src/lib/providers/` — add a new file + register in `registry.ts`.

### Data on disk

- `data/studio.sqlite` — providers, jobs, budget ledger  
- `data/videos/raw/` — downloaded MP4s  
- `data/uploads/` — I2V images  

Do not commit `data/` (gitignored except `.gitkeep`).

### Budget

Default **$10/month** and max jobs; editable under **Budget**. HappyWan estimates use International list rates from project research (output-only T2V/I2V). Jobs over remaining budget are **blocked**.

---

## العربية — التشغيل محليًا

```bash
cd local-studio
npm install
npm run dev -- -H 127.0.0.1 -p 3000
```

افتح [http://127.0.0.1:3000](http://127.0.0.1:3000).

### إضافة مفتاح API

1. صفحة **مزودون / Providers**.
2. اختر قالب **Generic** أو **HappyWan**.
3. ضع Base URL (لـ HappyWan: مضيف مساحة العمل في Model Studio).
4. الصق المفتاح — يُحفظ على السيرفر فقط داخل SQLite المحلي.
5. عيّن معرّف النموذج ثم احفظ وابدأ التوليد من الصفحة الرئيسية.

### إضافة مزود جديد

الواجهة: اسم، Base URL، أسلوب الترويسة، `createJob`، `pollJob`، رابط النتيجة. سجّل المحوّل في `src/lib/providers/registry.ts`.

### الميزانية

حد شهري قابل للضبط (~10$). المهام التي تتجاوز المتبقي تُرفض.

---

## Deferred / مؤجّل

- FFmpeg montage, Whisper captions, TTS  
- HappyWan `edit` / `extend` modes  
- Public URL hosting for I2V (some APIs reject data URLs)  
- Multi-user / SaaS  
