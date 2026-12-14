/// Resolves official Honda 2-Wheeler India accessory images in a consistent
/// white-background studio style, falling back by category when an accessory
/// has no custom imageUrl (or has a generic placeholder URL).
class AccessoryImageHelper {
  static const String _base =
      'https://edge.sitecorecloud.io/hondamotorc388f-hmsi8ece-prodb777-e813/media/Project/HONDA2WI/honda2wheelersindia/accessories';

  static const String fullFaceHelmet =
      '$_base/Wearable-Accessories/Helmets/Full-Face/Non-Painted-Economic-Helmet/SPFFLHEL101BB.jpg?h=518&iar=0&w=690';
  static const String halfFaceHelmet =
      '$_base/helmet/SPHFLHELEH001.jpg?h=2560&iar=0&w=2560';
  static const String standardKit =
      '$_base/redwing/activa/guard-kit-ss-activa110.jpg?h=518&iar=0&w=690';
  static const String optionalKit =
      '$_base/redwing/activa/kit-usb-type-c-activa110.jpg?h=518&iar=0&w=690';
  static const String ceramicPolish =
      '$_base/chemicals/Honda-LIQUID-SHINE-POLISH-FRONT-1-1.jpg?h=2076&iar=0&w=2760';
  static const String seatCover =
      '$_base/redwing/activa/seat-cover-premium-activa110.jpg?h=518&iar=0&w=690';
  static const String guardKit =
      '$_base/redwing/activa/guard-kit-ss-with-foot-rest.jpg?h=518&iar=0&w=690';
  static const String rearCarrier =
      '$_base/motorcycle/shine100dx/Rear-Carrier-Chrome-Shine100.png?h=518&iar=0&w=690';

  static String? resolve(Map<String, dynamic> acc) {
    final rawUrl = acc['imageUrl']?.toString().trim() ?? '';
    if (rawUrl.isNotEmpty && !rawUrl.contains('associerires.jpg')) {
      return rawUrl;
    }

    final n = (acc['name'] ?? '').toString().toLowerCase();
    final pt = (acc['productType'] ?? '').toString().toLowerCase();

    if (n.contains('half face') || n.contains('open face') || n.contains('hf ')) {
      return halfFaceHelmet;
    }
    if (n.contains('helmet') || pt.contains('helmet')) {
      return fullFaceHelmet;
    }
    if (n.contains('ceramic') ||
        n.contains('polish') ||
        n.contains('wax') ||
        pt.contains('care')) {
      return ceramicPolish;
    }
    if (n.contains('standard accessories') || acc['isStandard'] == true) {
      return standardKit;
    }
    if (n.contains('optional accessories')) {
      return optionalKit;
    }
    if (n.contains('seat cover')) {
      return seatCover;
    }
    if (n.contains('guard')) {
      return guardKit;
    }
    if (n.contains('carrier')) {
      return rearCarrier;
    }
    // Extended Warranty & RSA keep their clean vector icon fallback
    return null;
  }
}
