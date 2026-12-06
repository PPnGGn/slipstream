import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:slipstream/app/di/injector.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/core/ui/widgets/page_header.dart';
import 'package:slipstream/core/ui/widgets/radio_dot.dart';
import 'package:slipstream/features/connection_mode/cubit/connection_mode_cubit.dart';
import 'package:slipstream/features/connection_mode/ui/connection_mode_labels.dart';
import 'package:slipstream/features/settings/ui/widgets/reconnect_hint.dart';
import 'package:slipstream/features/settings/ui/widgets/settings_card.dart';
import 'package:slipstream/features/settings/ui/widgets/settings_row.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';
import 'package:slipstream/l10n/l10n_context.dart';

/// Settings → Connection mode (Windows): the tunnel or the system proxy.
/// The choice is read at the next connection.
class ConnectionModePage extends StatelessWidget {
  const ConnectionModePage({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = getIt<ConnectionModeCubit>();
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            PageHeader(title: context.l10n.connectionModeTitle),
            Expanded(
              child: BlocBuilder<ConnectionModeCubit, WindowsConnectionMode>(
                bloc: cubit,
                builder: (context, selected) => ListView(
                  padding: const .fromLTRB(20, 0, 20, 28),
                  children: [
                    SectionHeader(context.l10n.connectionModeHeader, top: 14),
                    SettingsGroup(
                      children: [
                        for (final mode in WindowsConnectionMode.values)
                          SettingsRow(
                            title: connectionModeLabel(context.l10n, mode),
                            subtitle: connectionModeHint(context.l10n, mode),
                            trailing: RadioDot(selected: mode == selected),
                            onTap: () {
                              cubit.setMode(mode);
                              notifyIfTunnelActive(
                                context.l10n,
                                getIt<VpnServiceCubit>(),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
