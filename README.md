# Smart Ambulance Flutter App - SIH 2026

## 1. Requirements

Install:
- Flutter SDK
- Android Studio
- Android SDK
- A physical Android phone or emulator

## 2. Create Flutter platform files

Because the core source is supplied here, run:

flutter create .

from the project root if Android Studio needs regenerated Flutter platform files.

Then replace the generated `pubspec.yaml`, `lib/main.dart`, and Android manifest with the files in this ZIP.

## 3. Install packages

flutter pub get

## 4. Google Maps API key

Create a Google Maps API key and put it in:

android/app/src/main/AndroidManifest.xml

Replace:

YOUR_GOOGLE_MAPS_API_KEY

with your key.

Enable Maps SDK for Android in Google Cloud.

## 5. Start backend

Use the Node.js backend from the companion Smart Ambulance project:

cd backend
npm install
npm start

The Flutter app expects:

http://10.0.2.2:5000/api

for Android Emulator.

For a real Android phone connected to the same Wi-Fi as your computer, change `apiBaseUrl` in `lib/main.dart` to:

http://YOUR-PC-IP:5000/api

Example:

http://192.168.1.10:5000/api

Also make sure port 5000 is allowed through your firewall.

## 6. Run app

flutter run

## 7. Build APK

flutter build apk --release

APK will normally be generated under:

build/app/outputs/flutter-apk/app-release.apk

## Features

- Double-tap SOS
- GPS capture
- Nearest ambulance assignment through Node.js backend
- AI/heuristic ETA
- Live ambulance movement simulation
- Hospital emergency alert
- Google Maps tracking
- SIH methodology process screen

This is a hackathon/demo app. For real emergency use, add authentication, secure storage, real ambulance GPS, verified hospital integration, production routing/traffic APIs, notifications, audit logs, and fail-safe communication.
