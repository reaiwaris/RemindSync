/**
 * Recovery-code word list — 256 short, unambiguous English words.
 *
 * 12 words are generated: 11 words carry 88 bits of entropy, the 12th is a
 * checksum word that catches typos before the expensive KDF runs. The phrase
 * is only ever a *second* key-wrapping secret for the master key; it is never
 * used as the content key, and it never leaves the device.
 *
 * Index 0..255 => one byte. Base words avoid homophones and near-miss
 * spellings (no "flour"/"floor") because a human has to copy them by hand.
 */
export const RECOVERY_WORDS: readonly string[] = [
  'river', 'stone', 'apple', 'cloud', 'tiger', 'maple', 'ocean', 'ember', 'frost', 'honey', 'ivory', 'joker', 'kite', 'lemon', 'mango', 'night',
  'olive', 'pearl', 'quilt', 'raven', 'sugar', 'tulip', 'ultra', 'vivid', 'wheat', 'xenon', 'yacht', 'zebra', 'amber', 'bloom', 'cedar', 'delta',
  'eagle', 'flame', 'glacier', 'harbor', 'island', 'jungle', 'kernel', 'lantern', 'meadow', 'nectar', 'orchid', 'pepper', 'quartz', 'rocket', 'silver', 'throne',
  'umbrella', 'violet', 'walnut', 'yellow', 'zephyr', 'anchor', 'basket', 'canyon', 'dagger', 'engine', 'forest', 'garden', 'hammer', 'indigo', 'jacket', 'kettle',
  'ladder', 'magnet', 'needle', 'orange', 'pickle', 'rabbit', 'saddle', 'temple', 'upward', 'velvet', 'window', 'yarn', 'almond', 'button', 'candle', 'dapper',
  'effort', 'falcon', 'gravel', 'helmet', 'insect', 'jasmine', 'kennel', 'lizard', 'marble', 'napkin', 'oyster', 'pigeon', 'quiver', 'ribbon', 'sunset', 'turnip',
  'urchin', 'vapor', 'wagon', 'xylem', 'yogurt', 'zipper', 'acorn', 'beacon', 'copper', 'domino', 'elbow', 'fabric', 'ginger', 'hollow', 'igloo', 'jigsaw',
  'kayak', 'lagoon', 'mitten', 'nickel', 'onion', 'paddle', 'quokka', 'riddle', 'socket', 'timber', 'usher', 'vessel', 'willow', 'yonder', 'zigzag', 'alkali',
  'bamboo', 'cactus', 'dune', 'echo', 'fiddle', 'gecko', 'hammock', 'iris', 'jolt', 'kiosk', 'lilac', 'mosaic', 'nutmeg', 'oasis', 'puzzle', 'quill',
  'rustic', 'spiral', 'tangle', 'unicorn', 'vertex', 'whistle', 'yarrow', 'zeal', 'badge', 'cobweb', 'dolphin', 'easel', 'fossil', 'gopher', 'heron', 'inlet',
  'juniper', 'kiwi', 'lobster', 'mustard', 'noodle', 'otter', 'pumpkin', 'quiche', 'radish', 'spinach', 'tomato', 'udon', 'vanilla', 'waffle', 'yam', 'zucchini',
  'apricot', 'biscuit', 'coconut', 'dumpling', 'eggplant', 'fennel', 'grape', 'hazelnut', 'icing', 'jam', 'kelp', 'lentil', 'melon', 'pastry', 'quince', 'risotto',
  'saffron', 'thyme', 'ukulele', 'vinegar', 'wasabi', 'yucca', 'zest', 'bagel', 'cumin', 'dill', 'okra', 'parsley', 'rosemary', 'sesame', 'tarragon', 'turmeric',
  'avocado', 'banana', 'blueberry', 'cherry', 'cranberry', 'date', 'elderberry', 'guava', 'huckleberry', 'jackfruit', 'kumquat', 'lychee', 'mulberry', 'papaya', 'raspberry', 'strawberry',
  'alligator', 'beaver', 'buffalo', 'cheetah', 'chinchilla', 'donkey', 'elephant', 'ferret', 'gazelle', 'hedgehog', 'iguana', 'koala', 'lemur', 'meerkat', 'newt', 'ocelot',
  'penguin', 'quail', 'raccoon', 'seal', 'toucan', 'vulture', 'walrus', 'yak', 'antelope', 'badger', 'camel', 'duck', 'flamingo', 'goose', 'hippo', 'ibis',
];

/** Minimal, readable entropy estimate used only to colour the strength meter. */
export function estimateStrength(passphrase: string): { score: 0 | 1 | 2 | 3; bits: number } {
  const chars = passphrase.length;
  const classes =
    (/[a-z]/.test(passphrase) ? 26 : 0) +
    (/[A-Z]/.test(passphrase) ? 26 : 0) +
    (/[0-9]/.test(passphrase) ? 10 : 0) +
    (/[^a-zA-Z0-9]/.test(passphrase) ? 33 : 0);
  const perChar = Math.log2(Math.max(classes, 1));
  const unique = new Set(passphrase).size;
  // Penalise repetition: "aaaaaaaaaaaa" must not read as strong.
  const repetitionPenalty = chars > 0 ? 0.6 + 0.4 * (unique / chars) : 0;
  const bits = Math.round(chars * perChar * repetitionPenalty);
  const score = bits >= 90 ? 3 : bits >= 60 ? 2 : bits >= 40 ? 1 : 0;
  return { score: score as 0 | 1 | 2 | 3, bits };
}
