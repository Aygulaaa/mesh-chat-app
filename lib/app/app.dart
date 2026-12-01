import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/ui/theme/app_theme.dart';
import '../features/ai/presentation/cubit/ai_settings_cubit.dart';
import '../features/chat/presentation/cubit/chat_list_cubit.dart';
import '../features/contacts/presentation/cubit/contacts_cubit.dart';
import '../features/identity/presentation/cubit/identity_cubit.dart';
import '../features/identity/presentation/pages/onboarding_page.dart';
import '../features/mesh/presentation/cubit/mesh_cubit.dart';
import '../features/stickers/presentation/cubit/stickers_cubit.dart';
import 'di/injection_container.dart';
import 'home_page.dart';

class MeshChatApp extends StatelessWidget {
  const MeshChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    // App-wide cubits live above MaterialApp so every pushed route (chat,
    // viewers) can read them.
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => sl<IdentityCubit>()..load()),
        BlocProvider(create: (_) => sl<MeshCubit>()),
        BlocProvider(create: (_) => sl<ContactsCubit>()),
        BlocProvider(create: (_) => sl<ChatListCubit>()),
        BlocProvider(create: (_) => sl<StickersCubit>()..load()),
        // Cheap: reads settings; loads nothing while AI is off.
        BlocProvider(create: (_) => sl<AiSettingsCubit>()),
      ],
      child: MaterialApp(
        title: 'Mesh Chat',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: BlocBuilder<IdentityCubit, IdentityState>(
          builder: (context, state) => AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            child: switch (state) {
              IdentityLoading() => const Scaffold(
                  key: ValueKey('loading'),
                  body: Center(child: CircularProgressIndicator()),
                ),
              IdentityMissing(:final error) =>
                OnboardingPage(key: const ValueKey('onboarding'), error: error),
              IdentityReady(:final identity) =>
                HomePage(key: const ValueKey('home'), identity: identity),
            },
          ),
        ),
      ),
    );
  }
}
