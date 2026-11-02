/// The shared 256-word recovery list and the 12-word recovery code.
///
/// The words are copied, in order, from the TypeScript source of truth
/// (`src/core/wordlist.ts`, `RECOVERY_WORDS`). The Kotlin client uses the same
/// list. A recovery code is eleven random words plus a checksum word; the
/// checksum is a rolling hash over the eleven indices:
///
///     acc = 0x9e
///     for each index: acc = (acc * 31 + index) & 0xff
///     checksum word = list[acc]
///
/// The string fed to Argon2id is
/// `remindsync:recovery:v1:` followed by the twelve lowercase words joined by
/// `-`, exactly as in the other two clients.
library;

import 'dart:math';

/// Recovery word generation, validation and normalisation.
class RecoveryWords {
  RecoveryWords._();

  /// Number of words the 256-entry list can encode.
  static const int listLength = 256;

  /// Number of words in a recovery code (11 data + 1 checksum).
  static const int wordCount = 12;

  /// Preference prefix for the recovery KDF input.
  static const String kekPrefix = 'remindsync:recovery:v1:';

  /// The fixed list. Index 0..255 maps to one byte.
  static const List<String> list = <String>[
    'river', 'stone', 'apple', 'cloud', 'tiger', 'maple', 'ocean', 'ember',
    'frost', 'honey', 'ivory', 'joker', 'kite', 'lemon', 'mango', 'night',
    'olive', 'pearl', 'quilt', 'raven', 'sugar', 'tulip', 'ultra', 'vivid',
    'wheat', 'xenon', 'yacht', 'zebra', 'amber', 'bloom', 'cedar', 'delta',
    'eagle', 'flame', 'glacier', 'harbor', 'island', 'jungle', 'kernel', 'lantern',
    'meadow', 'nectar', 'orchid', 'pepper', 'quartz', 'rocket', 'silver', 'throne',
    'umbrella', 'violet', 'walnut', 'yellow', 'zephyr', 'anchor', 'basket', 'canyon',
    'dagger', 'engine', 'forest', 'garden', 'hammer', 'indigo', 'jacket', 'kettle',
    'ladder', 'magnet', 'needle', 'orange', 'pickle', 'rabbit', 'saddle', 'temple',
    'upward', 'velvet', 'window', 'yarn', 'almond', 'button', 'candle', 'dapper',
    'effort', 'falcon', 'gravel', 'helmet', 'insect', 'jasmine', 'kennel', 'lizard',
    'marble', 'napkin', 'oyster', 'pigeon', 'quiver', 'ribbon', 'sunset', 'turnip',
    'urchin', 'vapor', 'wagon', 'xylem', 'yogurt', 'zipper', 'acorn', 'beacon',
    'copper', 'domino', 'elbow', 'fabric', 'ginger', 'hollow', 'igloo', 'jigsaw',
    'kayak', 'lagoon', 'mitten', 'nickel', 'onion', 'paddle', 'quokka', 'riddle',
    'socket', 'timber', 'usher', 'vessel', 'willow', 'yonder', 'zigzag', 'alkali',
    'bamboo', 'cactus', 'dune', 'echo', 'fiddle', 'gecko', 'hammock', 'iris',
    'jolt', 'kiosk', 'lilac', 'mosaic', 'nutmeg', 'oasis', 'puzzle', 'quill',
    'rustic', 'spiral', 'tangle', 'unicorn', 'vertex', 'whistle', 'yarrow', 'zeal',
    'badge', 'cobweb', 'dolphin', 'easel', 'fossil', 'gopher', 'heron', 'inlet',
    'juniper', 'kiwi', 'lobster', 'mustard', 'noodle', 'otter', 'pumpkin', 'quiche',
    'radish', 'spinach', 'tomato', 'udon', 'vanilla', 'waffle', 'yam', 'zucchini',
    'apricot', 'biscuit', 'coconut', 'dumpling', 'eggplant', 'fennel', 'grape', 'hazelnut',
    'icing', 'jam', 'kelp', 'lentil', 'melon', 'pastry', 'quince', 'risotto',
    'saffron', 'thyme', 'ukulele', 'vinegar', 'wasabi', 'yucca', 'zest', 'bagel',
    'cumin', 'dill', 'okra', 'parsley', 'rosemary', 'sesame', 'tarragon', 'turmeric',
    'avocado', 'banana', 'blueberry', 'cherry', 'cranberry', 'date', 'elderberry', 'guava',
    'huckleberry', 'jackfruit', 'kumquat', 'lychee', 'mulberry', 'papaya', 'raspberry', 'strawberry',
    'alligator', 'beaver', 'buffalo', 'cheetah', 'chinchilla', 'donkey', 'elephant', 'ferret',
    'gazelle', 'hedgehog', 'iguana', 'koala', 'lemur', 'meerkat', 'newt', 'ocelot',
    'penguin', 'quail', 'raccoon', 'seal', 'toucan', 'vulture', 'walrus', 'yak',
    'antelope', 'badger', 'camel', 'duck', 'flamingo', 'goose', 'hippo', 'ibis',
  ];

  /// Eleven random words plus the checksum word.
  ///
  /// [random] is injected so callers (and tests) can reproduce a code; pass
  /// `Random.secure()` for real recovery codes.
  static List<String> generate(Random random) {
    final indices = List<int>.generate(11, (_) => random.nextInt(listLength));
    final words = <String>[
      for (final index in indices) list[index],
    ];
    words.add(list[_checksumIndex(indices)]);
    return words;
  }

  /// Whether [words] is twelve known words with a matching checksum.
  ///
  /// Words are trimmed and lowercased first, like [normalize] does for a string.
  static bool isWellFormed(List<String> words) {
    if (words.length != wordCount) return false;
    final indices = <int>[];
    for (final word in words) {
      final index = list.indexOf(word.trim().toLowerCase());
      if (index < 0) return false;
      indices.add(index);
    }
    return indices[11] == _checksumIndex(indices.sublist(0, 11));
  }

  /// The exact string fed to Argon2id for the recovery wrap.
  ///
  /// The words are normalized (lowercase, trimmed) and joined with `-`. The
  /// input is not required to be well formed here: callers validate first.
  static String kekInput(List<String> words) {
    final normalized = <String>[
      for (final word in words)
        if (word.trim().isNotEmpty) word.trim().toLowerCase(),
    ];
    return '$kekPrefix${normalized.join('-')}';
  }

  /// Splits free-form user input into lowercase words.
  ///
  /// Whitespace, commas and semicolons are all accepted as separators. Empty
  /// fragments are dropped.
  static List<String> normalize(String input) {
    return <String>[
      for (final word in input.toLowerCase().split(RegExp(r'[\s,;]+')))
        if (word.isNotEmpty) word,
    ];
  }

  static int _checksumIndex(List<int> indices) {
    var acc = 0x9e;
    for (final index in indices) {
      acc = (acc * 31 + index) & 0xff;
    }
    return acc;
  }
}
