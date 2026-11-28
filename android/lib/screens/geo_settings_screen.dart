import 'package:flutter/material.dart';
import '../services/geo_spoof_service.dart';

/// Manual geo-spoof controls: on/off, latitude, longitude, presets.
/// Applied to the in-app WebView on every page load.
class GeoSettingsScreen extends StatefulWidget {
  const GeoSettingsScreen({super.key});
  @override
  State<GeoSettingsScreen> createState() => _GeoSettingsScreenState();
}

class _GeoSettingsScreenState extends State<GeoSettingsScreen> {
  final store = GeoSpoofStore();
  GeoSpoofSettings settings = const GeoSpoofSettings();
  final _latController = TextEditingController();
  final _lngController = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    settings = await store.load();
    _latController.text = settings.latitude.toString();
    _lngController.text = settings.longitude.toString();
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());
    if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('مختصات درست نیست (عرض −۹۰ تا ۹۰، طول −۱۸۰ تا ۱۸۰).')),
      );
      return;
    }
    settings = GeoSpoofSettings(
      enabled: settings.enabled,
      latitude: lat,
      longitude: lng,
    );
    await store.save(settings);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('موقعیت ذخیره شد.')),
      );
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'بازگشت',
            onPressed: () => Navigator.pop(context),
          ),
          title: const Text('موقعیت جغرافیایی'),
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SwitchListTile(
                    title: const Text('جعل موقعیت (Geo Spoof)'),
                    subtitle: const Text(
                        'وقتی روشن است، مرورگر داخلی به‌جای موقعیت واقعی، مختصات زیر را نشان می‌دهد.'),
                    value: settings.enabled,
                    onChanged: (v) async {
                      settings = GeoSpoofSettings(
                        enabled: v,
                        latitude: settings.latitude,
                        longitude: settings.longitude,
                      );
                      await store.save(settings);
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _latController,
                    decoration: const InputDecoration(
                      labelText: 'عرض جغرافیایی (Latitude)',
                      hintText: '31.0',
                    ),
                    keyboardType:
                        const TextInputType.numberWithOptions(signed: true, decimal: true),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _lngController,
                    decoration: const InputDecoration(
                      labelText: 'طول جغرافیایی (Longitude)',
                      hintText: '-100.0',
                    ),
                    keyboardType:
                        const TextInputType.numberWithOptions(signed: true, decimal: true),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 12),
                  const Text('مکان‌های آماده:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final e in geoPresets.entries)
                        ActionChip(
                          label: Text(e.key),
                          onPressed: () {
                            _latController.text = e.value.$1.toString();
                            _lngController.text = e.value.$2.toString();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: _save,
                    child: const Text('ذخیره'),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'توضیح: این جعل موقعیت فقط در مرورگر داخلی اپ کار می‌کند. در تب کروم یا کروم کامپیوتر، از افزونه واقعی Geo Spoof کروم استفاده کنید.',
                    style: TextStyle(color: Colors.grey),
                  ),
                ],
              ),
      ),
    );
  }
}
