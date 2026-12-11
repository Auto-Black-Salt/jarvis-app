import 'package:flutter/material.dart';

import 'app/home_page.dart';
import 'app/jarvis_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = JarvisController()..start();
  runApp(JarvisApp(controller: controller));
}

class JarvisApp extends StatelessWidget {
  const JarvisApp({super.key, required this.controller});
  final JarvisController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Jarvis',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          colorScheme: ColorScheme.fromSeed(seedColor: jarvisGlow, brightness: Brightness.dark),
          scaffoldBackgroundColor: jarvisDark,
        ),
        home: HomePage(controller: controller),
      );
}
