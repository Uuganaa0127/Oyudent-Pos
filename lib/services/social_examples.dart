import 'social_catalog.dart';

// Fictional Messenger examples, kept completely separate from branch inventory.
const sampleMessages = <({String name, String text})>[
  (
    name: 'Номин Э.',
    text: 'Сайн байна уу? NovaFlow A2 2 г байгаа юу? Үнэ нь хэд вэ?',
  ),
  (name: 'Тэмүүлэн Г.', text: 'M razmeriin nitril beelii 2 hairtsag bnu?'),
  (name: 'Alex B.', text: 'Do you have Estelite Sigma A2? How much is it?'),
  (name: 'Саруул Б.', text: 'Filtek Flowable A3 өнгө байна уу?'),
  (
    name: 'Энхжин Д.',
    text: 'Tropicalgin 453 г-аас 6 уут авах гэсэн юм. Хүрэх үү?',
  ),
  (
    name: 'Бат М.',
    text: 'Амны хөндийн сканнер сонирхож байна. Ямар загварууд байна вэ?',
  ),
];

List<SocialItem> socialExamples({required bool centech}) {
  const rows = [
    ('Estelite Sigma', 'Tokuyama', 'A2 · 4 g', 'Restorative', 89000, 24),
    ('Prime & Bond NT', 'Dentsply', '5 ml', 'Restorative', 128000, 12),
    ('Mouth Mirror', 'Medesy', 'No. 5', 'Instruments', 18500, 35),
    ('Nitrile Gloves', 'MedPro', 'M · 100 pcs', 'Disposables', 26500, 48),
    ('Tropicalgin', 'Zhermack', '453 g', 'Impression', 38000, 4),
    ('K-Files', 'Mani', '25 mm · 6 pcs', 'Endodontics', 21500, 20),
    ('Filtek Flowable', '3M', 'A2 · 2 g', 'Restorative', 67000, 16),
    ('Surgical Masks', 'MedPro', '50 pcs', 'Disposables', 12000, 60),
    ('Sickle Scaler', 'Medesy', 'H6/H7', 'Instruments', 52000, 9),
    ('President Putty', 'Coltene', '2 × 300 ml', 'Impression', 215000, 8),
    ('Gutta-Percha', 'DiaDent', '15–40 · 120 pcs', 'Endodontics', 29000, 3),
    ('Cotton Rolls', 'MedPro', 'No. 2 · 100 pcs', 'Disposables', 8500, 75),
    ('Ketac Cem', '3M', '33 g + 12 ml', 'Restorative', 138000, 10),
    ('College Tweezers', 'Hu-Friedy', '15 cm', 'Instruments', 41000, 7),
    ('Impression Tray', 'ASA Dental', 'Upper M', 'Impression', 36500, 11),
    ('Saliva Ejectors', 'MedPro', '100 pcs', 'Disposables', 19500, 42),
  ];

  return [
    for (final (index, row) in rows.indexed)
      SocialItem(
        name: row.$1,
        aliases: row.$2,
        variant: row.$3,
        category: row.$4,
        sku: 'OD-${(index + 1).toString().padLeft(3, '0')}',
        barcode: '99000${(index + 1).toString().padLeft(3, '0')}',
        comparisonGroup: index == 6 ? 'demo-flowable' : '',
        price: row.$5,
        stock: centech ? row.$6 ~/ 2 : row.$6,
      ),
    const SocialItem(
      name: 'NovaFlow',
      sku: 'NF-A2',
      barcode: '99100001',
      variant: 'A2 · 2 g',
      price: 75000,
      stock: 0,
      comparisonGroup: 'demo-flowable',
    ),
    SocialItem(
      name: 'DentaFlow',
      sku: 'DF-A2',
      barcode: '99100002',
      variant: 'A2 · 2 g',
      price: 78500,
      stock: centech ? 3 : 9,
      comparisonGroup: 'demo-flowable',
    ),
  ];
}
