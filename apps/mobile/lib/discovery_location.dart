import 'package:geolocator/geolocator.dart';

typedef DiscoveryPosition = ({double lat, double lng});

DiscoveryPosition? _lastPosition;
DiscoveryPosition? get lastDiscoveryPosition => _lastPosition;

/// Ask only from a location control, and retain approximate coordinates in memory.
Future<DiscoveryPosition?> findDiscoveryPosition(
    {bool requestPermission = true}) async {
  final permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.deniedForever) return null;
  if (permission == LocationPermission.denied) {
    if (!requestPermission) return null;
    final granted = await Geolocator.requestPermission();
    if (granted == LocationPermission.denied ||
        granted == LocationPermission.deniedForever) {
      return null;
    }
  } else if (!requestPermission &&
      permission != LocationPermission.whileInUse &&
      permission != LocationPermission.always) {
    return null;
  }
  Position? position;
  if (!requestPermission) {
    try {
      position = await Geolocator.getLastKnownPosition();
    } on UnsupportedError {
      // Web may only support a current position.
    }
  }
  position ??= await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.medium,
      timeLimit: Duration(seconds: 8),
    ),
  );
  if (!requestPermission && _lastPosition != null) return _lastPosition;
  return _lastPosition = (
    lat: (position.latitude * 1000).round() / 1000,
    lng: (position.longitude * 1000).round() / 1000,
  );
}
