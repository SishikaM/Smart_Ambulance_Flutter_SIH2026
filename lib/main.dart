import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

const String apiBaseUrl = 'http://10.0.2.2:5000/api';

void main() {
  runApp(const SmartAmbulanceApp());
}

class SmartAmbulanceApp extends StatelessWidget {
  const SmartAmbulanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Smart Ambulance',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xff0B438F),
        ),
        useMaterial3: true,
      ),
      home: const AmbulanceHomePage(),
    );
  }
}

class AmbulanceHomePage extends StatefulWidget {
  const AmbulanceHomePage({super.key});

  @override
  State<AmbulanceHomePage> createState() => _AmbulanceHomePageState();
}

class _AmbulanceHomePageState extends State<AmbulanceHomePage> {
  GoogleMapController? mapController;

  LatLng? patientLocation;
  LatLng? ambulanceLocation;

  String locationText = 'Waiting for GPS...';
  String ambulanceText = 'No ambulance assigned';
  String hospitalText = 'Hospital not notified';
  String routeText = 'Route optimization starts after SOS.';
  String etaText = 'ETA: --';
  String distanceText = '--';
  String statusText = 'SYSTEM READY';

  bool emergencyActive = false;
  bool hospitalAlert = false;

  double trackingProgress = 0;

  Timer? trackingTimer;

  Set<Marker> markers = {};
  Set<Polyline> polylines = {};

  @override
  void initState() {
    super.initState();
    captureGPS();
  }

  @override
  void dispose() {
    trackingTimer?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------
  // GPS LOCATION
  // ------------------------------------------------------------

  Future<void> captureGPS() async {
    try {
      bool serviceEnabled =
          await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        setState(() {
          locationText = 'Please enable GPS.';
        });
        return;
      }

      LocationPermission permission =
          await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission =
            await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        setState(() {
          locationText = 'GPS permission denied.';
        });
        return;
      }

      Position position =
          await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );

      LatLng location = LatLng(
        position.latitude,
        position.longitude,
      );

      setState(() {
        patientLocation = location;

        locationText =
            'Lat: ${position.latitude.toStringAsFixed(6)}\n'
            'Lng: ${position.longitude.toStringAsFixed(6)}';
      });

      updateMarkers();

      mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(
          location,
          15,
        ),
      );
    } catch (e) {
      setState(() {
        locationText = 'GPS error: $e';
      });
    }
  }

  // ------------------------------------------------------------
  // MARKERS
  // ------------------------------------------------------------

  void updateMarkers() {
    if (patientLocation == null) {
      return;
    }

    setState(() {
      markers = {
        Marker(
          markerId: const MarkerId('patient'),
          position: patientLocation!,
          infoWindow: const InfoWindow(
            title: 'Emergency Location',
          ),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueRed,
          ),
        ),

        if (ambulanceLocation != null)
          Marker(
            markerId: const MarkerId('ambulance'),
            position: ambulanceLocation!,
            infoWindow: const InfoWindow(
              title: 'Assigned Ambulance',
            ),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueBlue,
            ),
          ),
      };
    });
  }

  // ------------------------------------------------------------
  // SOS
  // ------------------------------------------------------------

  Future<void> sendSOS() async {
    if (patientLocation == null) {
      await captureGPS();
    }

    if (patientLocation == null) {
      showMessage(
        'GPS location is not available.',
      );
      return;
    }

    setState(() {
      emergencyActive = true;
      statusText = 'EMERGENCY ACTIVE';
      routeText =
          'Finding nearest available ambulance...';
    });

    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/sos'),
        headers: {
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'lat': patientLocation!.latitude,
          'lng': patientLocation!.longitude,
          'type': 'Accident',
        }),
      );

      if (response.statusCode != 200) {
        throw Exception(
          'Backend error ${response.statusCode}',
        );
      }

      final data = jsonDecode(response.body);

      final ambulance = data['ambulance'];
      final route = data['route'];

      LatLng ambulanceStart = LatLng(
        (route['start']['lat'] as num).toDouble(),
        (route['start']['lng'] as num).toDouble(),
      );

      setState(() {
        ambulanceLocation = ambulanceStart;

        ambulanceText =
            '${ambulance['name']}\n'
            'Vehicle: ${ambulance['vehicle']}';

        distanceText =
            '${data['distanceKm']} km';

        etaText =
            'ETA: ${data['etaMinutes']} min';

        routeText =
            'AI route selected with traffic-aware ETA.';

        trackingProgress = 0;
      });

      updateMarkers();

      drawRoute(
        ambulanceStart,
        patientLocation!,
      );

      startTracking(
        ambulanceStart,
        patientLocation!,
      );

      await sendHospitalAlert(data);
    } catch (e) {
      showMessage(
        'Backend connection failed.\n'
        'Please start Node.js backend.',
      );
    }
  }

  // ------------------------------------------------------------
  // ROUTE
  // ------------------------------------------------------------

  void drawRoute(
    LatLng start,
    LatLng end,
  ) {
    setState(() {
      polylines = {
        Polyline(
          polylineId:
              const PolylineId('ambulanceRoute'),
          points: [
            start,
            end,
          ],
          width: 6,
          patterns: [
            PatternItem.dash(18),
            PatternItem.gap(8),
          ],
        ),
      };
    });
  }

  // ------------------------------------------------------------
  // LIVE AMBULANCE TRACKING
  // ------------------------------------------------------------

  void startTracking(
    LatLng start,
    LatLng end,
  ) {
    trackingTimer?.cancel();

    double progress = 0;

    trackingTimer = Timer.periodic(
      const Duration(milliseconds: 800),
      (timer) {
        progress += 0.025;

        if (progress >= 1) {
          progress = 1;
          timer.cancel();
        }

        double lat =
            start.latitude +
                (end.latitude - start.latitude) *
                    progress;

        double lng =
            start.longitude +
                (end.longitude - start.longitude) *
                    progress;

        setState(() {
          ambulanceLocation =
              LatLng(lat, lng);

          trackingProgress = progress;
        });

        updateMarkers();

        if (progress == 1) {
          setState(() {
            statusText =
                'AMBULANCE ARRIVED';
          });
        }
      },
    );
  }

  // ------------------------------------------------------------
  // HOSPITAL ALERT
  // ------------------------------------------------------------

  Future<void> sendHospitalAlert(
    Map<String, dynamic> data,
  ) async {
    try {
      final response = await http.post(
        Uri.parse(
          '$apiBaseUrl/hospital-alert',
        ),
        headers: {
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'patient': {
            'lat':
                patientLocation!.latitude,
            'lng':
                patientLocation!.longitude,
          },
          'ambulanceId':
              data['ambulance']['id'],
          'etaMinutes':
              data['etaMinutes'],
          'emergencyType':
              'Accident',
        }),
      );

      if (response.statusCode == 200) {
        final result =
            jsonDecode(response.body);

        setState(() {
          hospitalAlert = true;

          hospitalText =
              '${result['hospital']['name']}\n'
              'Alert sent • ETA shared';
        });
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------
  // MESSAGE
  // ------------------------------------------------------------

  void showMessage(
    String message,
  ) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(
      SnackBar(
        content: Text(message),
      ),
    );
  }

  // ------------------------------------------------------------
  // UI
  // ------------------------------------------------------------

  @override
  Widget build(
    BuildContext context,
  ) {
    return Scaffold(
      backgroundColor:
          const Color(0xffF4F7FB),

      appBar: AppBar(
        backgroundColor:
            const Color(0xff092B67),

        foregroundColor:
            Colors.white,

        title: const Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          children: [
            Text(
              'SMART AMBULANCE',
              style: TextStyle(
                fontWeight:
                    FontWeight.w900,
                fontSize: 18,
              ),
            ),

            Text(
              'SIH 2026 • Emergency Response',
              style: TextStyle(
                fontSize: 11,
              ),
            ),
          ],
        ),

        actions: [
          Padding(
            padding:
                const EdgeInsets.only(
              right: 14,
            ),

            child: Icon(
              emergencyActive
                  ? Icons.warning_rounded
                  : Icons.verified_rounded,

              color: emergencyActive
                  ? Colors.redAccent
                  : Colors.greenAccent,
            ),
          ),
        ],
      ),

      body: SafeArea(
        child: ListView(
          padding:
              const EdgeInsets.all(16),

          children: [
            buildStatusCard(),

            const SizedBox(
              height: 14,
            ),

            buildSOSButton(),

            const SizedBox(
              height: 18,
            ),

            buildInfoGrid(),

            const SizedBox(
              height: 16,
            ),

            buildMap(),

            const SizedBox(
              height: 16,
            ),

            buildMethodology(),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------
  // STATUS CARD
  // ------------------------------------------------------------

  Widget buildStatusCard() {
    return Card(
      elevation: 0,

      color: emergencyActive
          ? const Color(0xffffeeee)
          : Colors.white,

      child: Padding(
        padding:
            const EdgeInsets.all(18),

        child: Row(
          children: [
            CircleAvatar(
              radius: 25,

              backgroundColor:
                  emergencyActive
                      ? Colors.red
                      : const Color(
                          0xff0B438F,
                        ),

              child: Icon(
                emergencyActive
                    ? Icons.warning
                    : Icons.local_hospital,

                color: Colors.white,
              ),
            ),

            const SizedBox(
              width: 14,
            ),

            Expanded(
              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,

                children: [
                  Text(
                    statusText,

                    style:
                        const TextStyle(
                      fontWeight:
                          FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),

                  const SizedBox(
                    height: 4,
                  ),

                  const Text(
                    'Fast ambulance allocation • GPS • Hospital coordination',

                    style:
                        TextStyle(
                      color: Colors.grey,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------
  // SOS BUTTON
  // ------------------------------------------------------------

  Widget buildSOSButton() {
    return Column(
      children: [
        GestureDetector(
          onDoubleTap: sendSOS,

          child: Container(
            width: 155,
            height: 155,

            decoration:
                BoxDecoration(
              shape:
                  BoxShape.circle,

              color:
                  const Color(
                0xffDF1F26,
              ),

              border:
                  Border.all(
                color:
                    const Color(
                  0xffffc8c8,
                ),
                width: 9,
              ),

              boxShadow: const [
                BoxShadow(
                  color:
                      Color(0x40000000),

                  blurRadius: 18,

                  offset:
                      Offset(0, 8),
                ),
              ],
            ),

            child:
                const Column(
              mainAxisAlignment:
                  MainAxisAlignment.center,

              children: [
                Icon(
                  Icons.sos,
                  color:
                      Colors.white,
                  size: 48,
                ),

                Text(
                  'SOS',

                  style:
                      TextStyle(
                    color:
                        Colors.white,
                    fontSize: 32,
                    fontWeight:
                        FontWeight.w900,
                  ),
                ),

                Text(
                  'DOUBLE TAP',

                  style:
                      TextStyle(
                    color:
                        Colors.white,
                    fontSize: 11,
                    fontWeight:
                        FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(
          height: 8,
        ),

        const Text(
          'Double-tap SOS to request nearest ambulance',

          style:
              TextStyle(
            fontWeight:
                FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------
  // INFORMATION CARDS
  // ------------------------------------------------------------

  Widget buildInfoGrid() {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: infoCard(
                Icons.location_on,
                'GPS LOCATION',
                locationText,
                const Color(
                  0xffD92929,
                ),
                () => captureGPS(),
              ),
            ),

            const SizedBox(
              width: 10,
            ),

            Expanded(
              child: infoCard(
                Icons.local_shipping,
                'AMBULANCE',
                ambulanceText,
                const Color(
                  0xff0B438F,
                ),
                null,
              ),
            ),
          ],
        ),

        const SizedBox(
          height: 10,
        ),

        Row(
          children: [
            Expanded(
              child: infoCard(
                Icons.psychology,
                'AI ROUTE & ETA',
                '$distanceText\n'
                    '$etaText\n'
                    '$routeText',
                const Color(
                  0xff7138A8,
                ),
                null,
              ),
            ),

            const SizedBox(
              width: 10,
            ),

            Expanded(
              child: infoCard(
                Icons.local_hospital,
                'HOSPITAL ALERT',
                hospitalText,
                const Color(
                  0xff15945F,
                ),
                null,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget infoCard(
    IconData icon,
    String title,
    String text,
    Color color,
    VoidCallback? action,
  ) {
    return Card(
      elevation: 0,

      color: Colors.white,

      child: Padding(
        padding:
            const EdgeInsets.all(14),

        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          children: [
            Icon(
              icon,
              color: color,
              size: 30,
            ),

            const SizedBox(
              height: 8,
            ),

            Text(
              title,

              style:
                  TextStyle(
                color: color,
                fontWeight:
                    FontWeight.w900,
                fontSize: 12,
              ),
            ),

            const SizedBox(
              height: 7,
            ),

            Text(
              text,

              maxLines: 6,

              overflow:
                  TextOverflow.ellipsis,

              style:
                  const TextStyle(
                fontSize: 12,
                height: 1.4,
              ),
            ),

            if (action != null)
              TextButton(
                onPressed: action,
                child:
                    const Text(
                  'Refresh GPS',
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------
  // GOOGLE MAP
  // ------------------------------------------------------------

  Widget buildMap() {
    return Card(
      elevation: 0,

      clipBehavior:
          Clip.antiAlias,

      child: Column(
        crossAxisAlignment:
            CrossAxisAlignment.start,

        children: [
          const Padding(
            padding:
                EdgeInsets.fromLTRB(
              16,
              16,
              16,
              10,
            ),

            child: Row(
              children: [
                Icon(
                  Icons.map,
                  color:
                      Color(0xff0B438F),
                ),

                SizedBox(
                  width: 8,
                ),

                Text(
                  'LIVE AMBULANCE TRACKING',

                  style:
                      TextStyle(
                    fontWeight:
                        FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),

          SizedBox(
            height: 330,

            child: GoogleMap(
              initialCameraPosition:
                  const CameraPosition(
                target:
                    LatLng(
                  13.0827,
                  80.2707,
                ),
                zoom: 13,
              ),

              myLocationEnabled:
                  true,

              myLocationButtonEnabled:
                  true,

              zoomControlsEnabled:
                  false,

              markers: markers,

              polylines:
                  polylines,

              onMapCreated:
                  (controller) {
                mapController =
                    controller;
              },
            ),
          ),

          if (emergencyActive)
            Padding(
              padding:
                  const EdgeInsets.all(
                12,
              ),

              child: Column(
                children: [
                  LinearProgressIndicator(
                    value:
                        trackingProgress,
                  ),

                  const SizedBox(
                    height: 6,
                  ),

                  Text(
                    'Ambulance ${(trackingProgress * 100).round()}% to destination',

                    style:
                        const TextStyle(
                      fontWeight:
                          FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------
  // METHODOLOGY
  // ------------------------------------------------------------

  Widget buildMethodology() {
    final steps = [
      'Emergency Detected',
      'Double-Tap SOS',
      'GPS Location',
      'Nearest Ambulance',
      'AI Route & ETA',
      'Live Tracking',
      'Hospital Alert',
      'Emergency Preparation',
    ];

    return Card(
      elevation: 0,

      child: Padding(
        padding:
            const EdgeInsets.all(16),

        child: Column(
          crossAxisAlignment:
              CrossAxisAlignment.start,

          children: [
            const Text(
              'METHODOLOGY / PROCESS',

              style:
                  TextStyle(
                fontWeight:
                    FontWeight.w900,

                color:
                    Color(0xff0B438F),
              ),
            ),

            const SizedBox(
              height: 12,
            ),

            ...List.generate(
              steps.length,
              (index) {
                return ListTile(
                  dense: true,

                  leading:
                      CircleAvatar(
                    radius: 15,

                    backgroundColor:
                        const Color(
                      0xff0B438F,
                    ),

                    child: Text(
                      '${index + 1}',

                      style:
                          const TextStyle(
                        color:
                            Colors.white,
                        fontSize: 12,
                      ),
                    ),
                  ),

                  title: Text(
                    steps[index],

                    style:
                        const TextStyle(
                      fontWeight:
                          FontWeight.w700,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}