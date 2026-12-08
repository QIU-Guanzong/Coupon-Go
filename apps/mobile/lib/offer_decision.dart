import 'package:flutter/material.dart';

import 'language.dart';
import 'models.dart' show MealFilter;

class MealFilterChips extends StatelessWidget {
  const MealFilterChips(this.selected, this.onToggle,
      {super.key, this.withBudget = true});
  final Set<MealFilter> selected;
  final ValueChanged<MealFilter> onToggle;
  final bool withBudget;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        for (final field in MealFilter.values)
          if (withBudget || field != MealFilter.budget)
            Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  key: ValueKey('offer-filter-${field.id}'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  selected: selected.contains(field),
                  label: Text(context.tr(field.zh, field.en)),
                  onSelected: (_) => onToggle(field),
                )),
      ]);
}

class RelaxMealFilter extends StatelessWidget {
  const RelaxMealFilter(this.field, this.onToggle, {super.key});
  final MealFilter field;
  final ValueChanged<MealFilter> onToggle;
  @override
  Widget build(BuildContext context) => TextButton(
        key: const ValueKey('offer-relax-one'),
        onPressed: () => onToggle(field),
        child: Text(context.tr('放寬「${field.zh}」', 'Remove “${field.en}”')),
      );
}
