import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import 'menu_models.dart';

class MenuRepository {
  MenuRepository(this._dio);
  final Dio _dio;

  Future<List<Category>> categories() async {
    final res = await _dio.get<List<dynamic>>('menu/categories/');
    return res.data!.map((e) => Category.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<MenuItem>> items() async {
    final res = await _dio.get<List<dynamic>>('menu/items/');
    return res.data!.map((e) => MenuItem.fromJson(e as Map<String, dynamic>)).toList();
  }
}

final menuRepositoryProvider = Provider((ref) => MenuRepository(ref.watch(dioProvider)));

final categoriesProvider = FutureProvider<List<Category>>(
  (ref) => ref.watch(menuRepositoryProvider).categories(),
);

final menuItemsProvider = FutureProvider<List<MenuItem>>(
  (ref) => ref.watch(menuRepositoryProvider).items(),
);

/// Selected category slug; null means "All".
class SelectedCategory extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? slug) => state = slug;
}

final selectedCategoryProvider = NotifierProvider<SelectedCategory, String?>(SelectedCategory.new);

class SearchQuery extends Notifier<String> {
  @override
  String build() => '';
  void set(String q) => state = q;
}

final searchQueryProvider = NotifierProvider<SearchQuery, String>(SearchQuery.new);

/// Menu items after applying the category chip and the search box (done locally:
/// the whole menu is small, so one request + client filtering feels instant).
final filteredItemsProvider = Provider<AsyncValue<List<MenuItem>>>((ref) {
  final category = ref.watch(selectedCategoryProvider);
  final query = ref.watch(searchQueryProvider).trim().toLowerCase();
  return ref.watch(menuItemsProvider).whenData((items) => items.where((i) {
        final matchCat = category == null || i.category == category;
        final matchQuery = query.isEmpty ||
            i.name.toLowerCase().contains(query) ||
            i.description.toLowerCase().contains(query);
        return matchCat && matchQuery;
      }).toList());
});
