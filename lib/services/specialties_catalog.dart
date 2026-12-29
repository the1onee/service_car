import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:barrr/data/collections.dart';

const partsOriginBySpecialtyId = {
  'parts_japanese': 'japanese',
  'parts_korean': 'korean',
  'parts_american': 'american',
  'parts_european': 'european',
  'parts_chinese': 'chinese',
  'parts_iranian': 'iranian',
  'german_parts': 'european',
  'part_koran': 'korean',
  'part_irani': 'iranian',
  'spec_mujf1soo': 'chinese',
};

/// يستنتج المنشأ من المعرّف أو من اسم الاختصاص (أمريكي / ياباني…).
String specialtyOriginOf(String id, [String nameAr = '']) {
  final fromId = partsOriginBySpecialtyId[id];
  if (fromId != null) return fromId;
  final n = nameAr
      .trim()
      .toLowerCase()
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي');
  if (n.contains('امريكي')) return 'american';
  if (n.contains('ياباني')) return 'japanese';
  if (n.contains('كوري')) return 'korean';
  if (n.contains('صيني')) return 'chinese';
  if (n.contains('ايراني')) return 'iranian';
  if (n.contains('الماني') || n.contains('اوروبي')) return 'european';
  return '';
}

class SpecialtyOption {
  const SpecialtyOption({
    required this.id,
    required this.nameAr,
    this.roles = const [],
    this.brandIds = const [],
  });

  final String id;
  final String nameAr;
  final List<String> roles;

  /// شركات السيارات لهذا الاختصاص — فارغة = يُفلتر بالمنشأ إن وُجد.
  final List<String> brandIds;

  /// منشأ الاختصاص من المعرّف أو الاسم، حتى لو لم تُملأ الشركات في الأدمن.
  String get originId => specialtyOriginOf(id, nameAr);
}

/// يحمّل اختصاصات الورش من كتالوج الأدمن.
/// [role] مثل `workshop` / `paintShop` / `oilWorkshop` — فارغ الأدوار = مناسب للجميع.
Future<List<SpecialtyOption>> loadWorkshopSpecialties({String? role}) async {
  final snap = await FirebaseFirestore.instance
      .collection(Cols.workshopSpecialties)
      .get();

  final list = <SpecialtyOption>[];
  for (final d in snap.docs) {
    final data = d.data();
    // مطابق للأدمن: active !== false
    if (data['active'] == false) continue;

    final roles = <String>[];
    final rawRoles = data['roles'];
    if (rawRoles is List) {
      for (final r in rawRoles) {
        if (r is String && r.trim().isNotEmpty) roles.add(r.trim());
      }
    }

    if (role != null &&
        role.isNotEmpty &&
        roles.isNotEmpty &&
        !roles.contains(role)) {
      continue;
    }

    final name = (data['nameAr'] as String?)?.trim();
    list.add(
      SpecialtyOption(
        id: d.id,
        nameAr: (name != null && name.isNotEmpty) ? name : d.id,
        roles: roles,
        brandIds: [
          if (data['brandIds'] case final List<dynamic> raw)
            ...raw.whereType<String>(),
        ],
      ),
    );
  }

  list.sort((a, b) => a.nameAr.compareTo(b.nameAr));
  return list;
}
