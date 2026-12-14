double _toDouble(dynamic v) => v is num ? v.toDouble() : double.parse(v.toString());

class Category {
  final int id;
  final String name;
  final String slug;

  const Category({required this.id, required this.name, required this.slug});

  factory Category.fromJson(Map<String, dynamic> j) =>
      Category(id: j['id'] as int, name: j['name'] as String, slug: j['slug'] as String);
}

class Variant {
  final int id;
  final String name;
  final double price;
  final bool isDefault;

  const Variant({required this.id, required this.name, required this.price, required this.isDefault});

  factory Variant.fromJson(Map<String, dynamic> j) => Variant(
        id: j['id'] as int,
        name: j['name'] as String,
        price: _toDouble(j['price']),
        isDefault: j['is_default'] as bool? ?? false,
      );
}

class AddOn {
  final int id;
  final String name;
  final double price;

  const AddOn({required this.id, required this.name, required this.price});

  factory AddOn.fromJson(Map<String, dynamic> j) =>
      AddOn(id: j['id'] as int, name: j['name'] as String, price: _toDouble(j['price']));
}

class MenuItem {
  final int id;
  final String name;
  final String slug;
  final String category;
  final String description;
  final double price;
  final String? imageUrl;
  final int spiceLevel;
  final bool jainAvailable;
  final bool isBestseller;
  final bool isAvailable;
  final int prepTimeMinutes;
  final List<Variant> variants;
  final List<AddOn> addOns;

  const MenuItem({
    required this.id,
    required this.name,
    required this.slug,
    required this.category,
    required this.description,
    required this.price,
    required this.imageUrl,
    required this.spiceLevel,
    required this.jainAvailable,
    required this.isBestseller,
    required this.isAvailable,
    required this.prepTimeMinutes,
    required this.variants,
    required this.addOns,
  });

  /// Lowest price shown on the card ("from ₹140" when there are variants).
  double get startingPrice =>
      variants.isEmpty ? price : variants.map((v) => v.price).reduce((a, b) => a < b ? a : b);

  factory MenuItem.fromJson(Map<String, dynamic> j) => MenuItem(
        id: j['id'] as int,
        name: j['name'] as String,
        slug: j['slug'] as String,
        category: j['category'] as String,
        description: j['description'] as String? ?? '',
        price: _toDouble(j['price']),
        imageUrl: j['image'] as String?,
        spiceLevel: j['spice_level'] as int? ?? 0,
        jainAvailable: j['jain_available'] as bool? ?? false,
        isBestseller: j['is_bestseller'] as bool? ?? false,
        isAvailable: j['is_available'] as bool? ?? true,
        prepTimeMinutes: j['prep_time_minutes'] as int? ?? 15,
        variants: (j['variants'] as List? ?? [])
            .map((e) => Variant.fromJson(e as Map<String, dynamic>))
            .toList(),
        addOns: (j['add_ons'] as List? ?? [])
            .map((e) => AddOn.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
