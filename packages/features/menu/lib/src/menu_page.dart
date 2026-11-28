import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:menu_feature/src/menu_bloc.dart';
import 'package:menu_feature/src/menu_view.dart';
import 'package:menu_feature/src/models.dart';
import 'package:menu_feature/src/synced_state.dart';

/// Shows the [MenuBloc]'s state, read from the widget tree.
class MenuPage extends StatelessWidget {
  /// Creates the page with the screen [title].
  const MenuPage({
    required this.title,
    this.onAddItem,
    this.actions = const [],
    super.key,
  });

  /// The screen title, usually the restaurant's name.
  final String title;

  /// Called with the item whose Add button the user tapped. When this is
  /// null, no item has an Add button. See [MenuView.onAddItem].
  final void Function(MenuItem item)? onAddItem;

  /// Widgets at the end of the app bar, such as the app's cart button.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MenuBloc, SyncedState<Menu>>(
      builder: (context, state) => MenuView(
        title: title,
        state: state,
        onAddItem: onAddItem,
        actions: actions,
        onRefresh: () {
          final bloc = context.read<MenuBloc>()
            ..add(const MenuRefreshRequested());
          return bloc.stream.firstWhere((state) => !state.refreshing);
        },
      ),
    );
  }
}
