import 'package:material_ui/material_ui.dart';

import 'pad_style.dart';

class KeyboardSheet extends StatefulWidget {
  const KeyboardSheet({super.key, required this.draft, required this.send});

  final TextEditingController draft;
  final bool Function(String, Map<String, Object?>) send;

  @override
  State<KeyboardSheet> createState() => _KeyboardSheetState();
}

class _KeyboardSheetState extends State<KeyboardSheet> {
  final _shortcut = TextEditingController();
  final _focus = FocusNode();
  final _modifiers = <String>{};
  bool _more = false;
  String? _error;

  @override
  void dispose() {
    _focus.dispose();
    _shortcut.dispose();
    super.dispose();
  }

  void _toggle(String key) {
    setState(() {
      if (!_modifiers.add(key)) _modifiers.remove(key);
      _shortcut.clear();
      _error = null;
    });
    _focus.requestFocus();
  }

  void _key(String key) {
    final chord = [..._modifiers, key].join('+');
    final sent = widget.send('key', {'key': chord});
    setState(() {
      _modifiers.clear();
      _shortcut.clear();
      _error = sent ? null : 'Key not sent. Reconnect to your PC.';
    });
    _focus.requestFocus();
  }

  void _typeShortcut(String value) {
    if (value.isEmpty || _modifiers.isEmpty) return;
    if (value == ' ') return _key('Space');
    if (value.length == 1 && RegExp('[a-zA-Z0-9]').hasMatch(value)) {
      return _key(value.toUpperCase());
    }
    _shortcut.clear();
    setState(() => _error = 'Choose a letter, number or key below.');
  }

  void _sendText() {
    final text = widget.draft.text;
    if (text.isEmpty) return;
    if (text.length > 256 || RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(text)) {
      setState(() => _error = 'Send up to 256 characters. Use ↵ for Enter.');
      return;
    }
    final sent = widget.send('text', {'text': text});
    if (sent) widget.draft.clear();
    setState(
      () => _error = sent ? null : 'Text not sent. Reconnect to your PC.',
    );
    _focus.requestFocus();
  }

  Widget _button(String key, String label, {bool modifier = false}) {
    final selected = modifier && _modifiers.contains(key);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Semantics(
          selected: selected,
          label: key,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: selected
                    ? const [Color(0xffffda88), amber]
                    : const [Color(0xff414142), Color(0xff2b2b2c)],
              ),
              border: Border.all(color: const Color(0x22ffffff)),
              borderRadius: BorderRadius.circular(9),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 5,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: selected ? Colors.black : frost,
                minimumSize: const Size(0, 42),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 3),
              ),
              onPressed: () => modifier ? _toggle(key) : _key(key),
              child: FittedBox(
                child: Text(
                  label,
                  style: TextStyle(fontSize: label.length == 1 ? 18 : 14),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shortcut = _modifiers.isNotEmpty;
    return Material(
      color: const Color(0xff212122),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white38,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Row(
                  children: [
                    const SizedBox(width: 6),
                    const Icon(Icons.keyboard_outlined, color: frost),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Keyboard',
                        style: TextStyle(
                          color: frost,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close keyboard',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: frost),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(3, 0, 3, 10),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xff181819),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xff625e58)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            autofocus: true,
                            focusNode: _focus,
                            controller: shortcut ? _shortcut : widget.draft,
                            minLines: 2,
                            maxLines: 4,
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.send,
                            enableSuggestions: false,
                            autocorrect: false,
                            onChanged: shortcut ? _typeShortcut : null,
                            onEditingComplete: () {},
                            onSubmitted: (_) =>
                                shortcut ? _key('Enter') : _sendText(),
                            decoration: InputDecoration(
                              hintText: shortcut
                                  ? "${_modifiers.join(' + ')} + …"
                                  : 'Type a message…',
                              errorText: _error,
                              errorMaxLines: 2,
                              filled: false,
                              contentPadding: const EdgeInsets.all(14),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: IconButton.filled(
                            style: IconButton.styleFrom(
                              backgroundColor: amber,
                              foregroundColor: graphite,
                            ),
                            tooltip: shortcut ? 'Cancel shortcut' : 'Send text',
                            onPressed: shortcut
                                ? () => setState(() {
                                    _modifiers.clear();
                                    _shortcut.clear();
                                    _error = null;
                                  })
                                : _sendText,
                            icon: Icon(
                              shortcut ? Icons.undo : Icons.send_rounded,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_more)
                  Wrap(
                    children: [
                      for (final key in [
                        'Delete',
                        'Home',
                        'End',
                        'PageUp',
                        'PageDown',
                        for (var i = 1; i <= 12; i++) 'F$i',
                      ])
                        TextButton(
                          onPressed: () => _key(key),
                          child: Text(key),
                        ),
                      if (!shortcut)
                        TextButton(
                          onPressed: () => _key('Win'),
                          child: const Text('Start'),
                        ),
                    ],
                  ),
                Row(
                  children: [
                    for (final key in ['Shift', 'Ctrl', 'Alt', 'Win'])
                      _button(key, key, modifier: true),
                    _button('Tab', 'Tab'),
                    IconButton(
                      tooltip: 'More keys',
                      onPressed: () => setState(() => _more = !_more),
                      icon: Icon(_more ? Icons.expand_less : Icons.more_horiz),
                    ),
                  ],
                ),
                Row(
                  children: [
                    _button('Escape', 'Esc'),
                    _button('ArrowLeft', '←'),
                    _button('ArrowUp', '↑'),
                    _button('ArrowDown', '↓'),
                    _button('ArrowRight', '→'),
                    _button('Backspace', '⌫'),
                    _button('Enter', '↵'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
