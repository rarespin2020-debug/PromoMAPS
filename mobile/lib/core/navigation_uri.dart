enum NavigationProvider { googleMaps, waze, appleMaps }

Uri googleMapsDirectionsUri(double latitude, double longitude) => Uri.https(
      'www.google.com',
      '/maps/dir/',
      {
        'api': '1',
        'destination': '$latitude,$longitude',
      },
    );

Uri wazeDirectionsUri(
  double latitude,
  double longitude, {
  String? address,
}) =>
    Uri.https('waze.com', '/ul', {
      'll': '$latitude,$longitude',
      'navigate': 'yes',
      if (address != null && address.trim().isNotEmpty) 'q': address,
    });

Uri appleMapsDirectionsUri(
  double latitude,
  double longitude, {
  String? address,
}) =>
    Uri.https('maps.apple.com', '/', {
      'daddr': address?.trim().isNotEmpty == true
          ? address!
          : '$latitude,$longitude',
      'dirflg': 'd',
    });

Uri geoNavigationUri(
  double latitude,
  double longitude, {
  String? address,
}) =>
    Uri(
      scheme: 'geo',
      path: '$latitude,$longitude',
      queryParameters: {
        'q': '$latitude,$longitude${address == null ? '' : ' ($address)'}',
      },
    );
