import 'package:robox_tv/catalog.dart';

// Simulated method channels exercise source selection and playback recovery.
Library mockLibrary(String address, Json config) => Library.fromJson(
  address,
  config,
  accepts: (s) =>
      s.supported ||
      (s.csp && RegExp(r'^csp_(?:[a-zA-Z0-9]+|S_zps)Guard$').hasMatch(s.api)),
);
