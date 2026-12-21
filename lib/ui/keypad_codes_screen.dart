import 'package:material_ui/material_ui.dart';
import 'widgets/keypad_codes_card.dart';

class KeypadCodesScreen extends StatelessWidget {
  const KeypadCodesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Codes clavier (KPD)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [KeypadCodesCard()],
      ),
    );
  }
}
