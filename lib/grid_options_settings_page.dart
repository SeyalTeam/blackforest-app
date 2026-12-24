import 'package:blackforest_app/app_grid_settings.dart';
import 'package:blackforest_app/common_scaffold.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class GridOptionsSettingsPage extends StatefulWidget {
  const GridOptionsSettingsPage({super.key});

  @override
  State<GridOptionsSettingsPage> createState() =>
      _GridOptionsSettingsPageState();
}

class _GridOptionsSettingsPageState extends State<GridOptionsSettingsPage> {
  @override
  void initState() {
    super.initState();
    AppGridSettings.init();
  }

  @override
  Widget build(BuildContext context) {
    return CommonScaffold(
      title: 'Grid Options',
      pageType: PageType.employee,
      hideBottomNavigationBar: true,
      showBackButtonInAppBar: true,
      showDefaultAppBarActions: false,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        color: const Color(0xFFF8F9FA),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
          children: [
            const Text(
              'Grid Options',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Choose 2 Grid or 3 Grid layout individually for each screen.',
              style: TextStyle(
                fontSize: 13.5,
                color: Colors.grey[600],
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 20),
            _GridOptionCard(
              title: 'Stock Order Sending',
              subtitle: 'Categories and items while sending stock orders',
              icon: Icons.outbox_rounded,
              valueListenable: AppGridSettings.stockOrderColumnCount,
              onSelect: AppGridSettings.setStockOrderColumnCount,
            ),
            const SizedBox(height: 16),
            _GridOptionCard(
              title: 'Stock Receiving',
              subtitle: 'Items while receiving stock orders',
              icon: Icons.move_to_inbox_rounded,
              valueListenable: AppGridSettings.stockReceivingColumnCount,
              onSelect: AppGridSettings.setStockReceivingColumnCount,
            ),
            const SizedBox(height: 16),
            _GridOptionCard(
              title: 'Billing',
              subtitle: 'Billing categories and products grid',
              icon: Icons.receipt_long_rounded,
              valueListenable: AppGridSettings.billingColumnCount,
              onSelect: AppGridSettings.setBillingColumnCount,
            ),
            const SizedBox(height: 16),
            _GridOptionCard(
              title: 'Return Order',
              subtitle: 'Return categories and products grid',
              icon: Icons.assignment_return_rounded,
              valueListenable: AppGridSettings.returnOrderColumnCount,
              onSelect: AppGridSettings.setReturnOrderColumnCount,
            ),
          ],
        ),
      ),
    );
  }
}

class _GridOptionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final ValueListenable<int> valueListenable;
  final Future<void> Function(int count) onSelect;

  const _GridOptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.valueListenable,
    required this.onSelect,
  });

  static const Color _accentColor = Color(0xFF0F766E);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: valueListenable,
      builder: (context, colCount, _) {
        final is3Col = colCount == 3;
        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.grey.shade200),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _accentColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: _accentColor, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.black87,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey[600],
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          is3Col
                              ? 'Active: 3 columns per row'
                              : 'Active: 2 columns per row (Default)',
                          style: const TextStyle(
                            fontSize: 12,
                            color: _accentColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    _buildGridChoiceButton(
                      label: '2 Grid',
                      icon: Icons.view_column_rounded,
                      selected: !is3Col,
                      onTap: () => onSelect(2),
                    ),
                    _buildGridChoiceButton(
                      label: '3 Grid',
                      icon: Icons.grid_view_rounded,
                      selected: is3Col,
                      onTap: () => onSelect(3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildGridChoiceButton({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? _accentColor : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: _accentColor.withValues(alpha: 0.25),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? Colors.white : Colors.black54,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
