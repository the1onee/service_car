class Cols {
  static const users = 'users';
  static const services = 'services';
  static const vehicleTypes = 'vehicleTypes';
  static const workshopSpecialties = 'workshopSpecialties';
  static const carBrands = 'carBrands';
  static const carModels = 'carModels';
  static const carYears = 'carYears';
  static const oilTypes = 'oilTypes';
  static const jobs = 'jobs';
  static const jobOffers = 'jobOffers';
  /// موقع دقيق منفصل عن مستند الطلب (يُكشف للفني بعد التعيين).
  static const jobLocations = 'jobLocations';
  static const appSettings = 'appSettings';
  static const cities = 'cities';
  static const serviceAreas = 'serviceAreas';
  static const walletEntries = 'walletEntries';
  static const walletTopUps = 'walletTopUps';
  static const notifications = 'notifications';
  static const supportTickets = 'supportTickets';
  /// مطالبات الضمان المرتبطة بطلب مكتمل (ليست طلبًا جديدًا).
  static const warrantyClaims = 'warrantyClaims';
  /// فهرس أرقام الهاتف: phoneRegistry/{9647…} → { uid }
  static const phoneRegistry = 'phoneRegistry';
  /// قفل زيارة المزوّد: providerSlots/{providerId} → { activeJobId }
  static const providerSlots = 'providerSlots';
  /// توكن FCM: userTokens/{uid} → { token } (خاص بصاحبه والسيرفر).
  static const userTokens = 'userTokens';
  /// جهاز فتح التطبيق قبل تسجيل الدخول: installTokens/{installId}.
  static const installTokens = 'installTokens';
}
