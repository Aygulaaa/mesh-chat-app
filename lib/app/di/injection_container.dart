import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/ai_constants.dart';

import '../../core/background/background_service.dart';
import '../../core/crypto/crypto_service.dart';
import '../../core/database/app_database.dart';
import '../../core/lifecycle/app_visibility.dart';
import '../../core/mesh/mesh_node.dart';
import '../../core/mesh/transport/ble/ble_mesh_transport.dart';
import '../../core/mesh/transport/mesh_transport.dart';
import '../../core/mesh/transport/multi_transport.dart';
import '../../core/mesh/transport/p2p/native_p2p_transport.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/permissions/permission_service.dart';
import '../../core/power/mesh_power_controller.dart';
import '../../core/power/power_profile.dart';
import '../../core/storage/media_store.dart';
import '../../features/ai/data/ai_runtime.dart';
import '../../features/ai/data/assistant/assistant_repository_impl.dart';
import '../../features/ai/data/chat_ai/chat_assist_service.dart';
import '../../features/ai/data/device/ai_device.dart';
import '../../features/ai/data/engine/edge_ai_engine.dart';
import '../../features/ai/data/knowledge/knowledge_repository_impl.dart';
import '../../features/ai/data/local/ai_local_data_source.dart';
import '../../features/ai/data/mesh/ai_mesh_data_source.dart';
import '../../features/ai/data/mesh/provider_selection.dart';
import '../../features/ai/data/mesh/provider_service.dart';
import '../../features/ai/data/mesh/remote_inference_client.dart';
import '../../features/ai/data/metrics/benchmark_runner.dart';
import '../../features/ai/data/models/model_repository_impl.dart';
import '../../features/ai/data/scheduler/inference_scheduler.dart';
import '../../features/ai/data/settings/ai_settings_repository_impl.dart';
import '../../features/ai/domain/repositories/ai_repositories.dart';
import '../../features/ai/domain/services/ai_services.dart';
import '../../features/ai/presentation/cubit/ai_debug_cubit.dart';
import '../../features/ai/presentation/cubit/ai_settings_cubit.dart';
import '../../features/ai/presentation/cubit/assistant_cubit.dart';
import '../../features/ai/presentation/cubit/chat_ai_cubits.dart';
import '../../features/chat/data/datasources/attachment_local_data_source.dart';
import '../../features/chat/data/datasources/chat_mesh_data_source.dart';
import '../../features/chat/data/datasources/message_local_data_source.dart';
import '../../features/chat/data/device/media_picker_impl.dart';
import '../../features/chat/data/device/voice_recorder_impl.dart';
import '../../features/chat/data/media/media_processor.dart';
import '../../features/chat/data/repositories/chat_repository_impl.dart';
import '../../features/chat/data/transfer/file_transfer_manager.dart';
import '../../features/chat/data/transfer/transfer_stats.dart';
import '../../features/chat/domain/repositories/chat_repository.dart';
import '../../features/chat/domain/services/device_media.dart';
import '../../features/chat/domain/usecases/chat_usecases.dart';
import '../../features/chat/presentation/cubit/chat_cubit.dart';
import '../../features/chat/presentation/cubit/chat_list_cubit.dart';
import '../../features/contacts/data/datasources/contact_local_data_source.dart';
import '../../features/contacts/data/datasources/peer_discovery_data_source.dart';
import '../../features/contacts/data/repositories/contact_repository_impl.dart';
import '../../features/contacts/domain/repositories/contact_repository.dart';
import '../../features/contacts/domain/usecases/contact_usecases.dart';
import '../../features/contacts/presentation/cubit/contacts_cubit.dart';
import '../../features/identity/data/datasources/identity_local_data_source.dart';
import '../../features/identity/data/repositories/identity_repository_impl.dart';
import '../../features/identity/domain/repositories/identity_repository.dart';
import '../../features/identity/domain/usecases/identity_usecases.dart';
import '../../features/identity/presentation/cubit/identity_cubit.dart';
import '../../features/mesh/data/repositories/mesh_repository_impl.dart';
import '../../features/mesh/domain/repositories/mesh_repository.dart';
import '../../features/mesh/domain/usecases/mesh_usecases.dart';
import '../../features/mesh/presentation/cubit/mesh_cubit.dart';
import '../../features/stickers/data/repositories/sticker_repository_impl.dart';
import '../../features/stickers/domain/repositories/sticker_repository.dart';
import '../../features/stickers/domain/usecases/sticker_usecases.dart';
import '../../features/stickers/presentation/cubit/stickers_cubit.dart';
import '../notifications/message_notifier.dart';

/// Service locator. This is the **composition root**: the only place that
/// knows which concrete class implements which interface. To swap BLE for
/// another radio, change one line here.
final GetIt sl = GetIt.instance;

Future<void> initDependencies() async {
  // ---------------------------------------------------------------- core
  final mediaStore = MediaStore(await getApplicationDocumentsDirectory());
  await mediaStore.ensureDirs();
  sl
    ..registerLazySingleton<TransferStatsLog>(
      () => TransferStatsLog(File(p.join(mediaStore.root.path, 'transfer_stats.jsonl'))),
    )
    ..registerLazySingleton<CryptoService>(CryptoService.new)
    ..registerLazySingleton<PermissionService>(PermissionService.new)
    ..registerSingleton<AppVisibility>(AppVisibility())
    ..registerLazySingleton<BackgroundService>(BackgroundService.new)
    ..registerLazySingleton<NotificationService>(NotificationService.new)
    // Android: Nearby Connections (Bluetooth Classic / Wi-Fi, much faster)
    // next to BLE; MultiTransport sends over the best radio per neighbour
    // and falls back to BLE. iPhones have no Multipeer side yet and BLE is
    // the only radio that links Android with iPhone.
    ..registerLazySingleton<MeshTransport>(
      () => Platform.isAndroid
          ? MultiTransport([NativeP2pTransport(), BleMeshTransport()])
          : BleMeshTransport(),
    )
    ..registerLazySingleton<MeshNode>(
      () => MeshNode(transport: sl<MeshTransport>()),
    )
    ..registerLazySingleton(
      () => MeshPowerController(
        node: sl(),
        visibility: sl(),
        background: sl(),
      ),
    )
    ..registerSingleton<MediaStore>(mediaStore);
  sl.registerSingleton<AppDatabase>(await AppDatabase.open());

  // ------------------------------------------------------------ identity
  sl
    ..registerLazySingleton(
      () => IdentityLocalDataSource(const FlutterSecureStorage()),
    )
    ..registerLazySingleton<IdentityRepository>(
      () => IdentityRepositoryImpl(local: sl(), crypto: sl()),
    )
    ..registerLazySingleton(() => GetIdentity(sl()))
    ..registerLazySingleton(() => CreateIdentity(sl()))
    ..registerLazySingleton(() => GetContactCard(sl()))
    ..registerFactory(
      () => IdentityCubit(getIdentity: sl(), createIdentity: sl()),
    );

  // ------------------------------------------------------------ contacts
  sl
    ..registerLazySingleton(() => ContactLocalDataSource(sl()))
    ..registerLazySingleton(
      () => PeerDiscoveryDataSource(node: sl(), crypto: sl()),
    )
    // Repositories that listen to the mesh are created eagerly (below) so
    // no packet is missed.
    ..registerLazySingleton<ContactRepository>(
      () => ContactRepositoryImpl(local: sl(), discovery: sl(), crypto: sl()),
    )
    ..registerLazySingleton(() => WatchContacts(sl()))
    ..registerLazySingleton(() => GetContact(sl()))
    ..registerLazySingleton(() => AddContactFromQr(sl()))
    ..registerFactory(
      () => ContactsCubit(watchContacts: sl(), addContactFromQr: sl()),
    );

  // ------------------------------------------------------------ stickers
  sl
    ..registerLazySingleton<StickerRepository>(
      () => StickerRepositoryImpl(bundle: rootBundle, store: sl()),
    )
    ..registerLazySingleton(() => GetStickerPacks(sl()))
    ..registerLazySingleton(() => ImportCustomSticker(sl()))
    ..registerLazySingleton(() => DeleteCustomSticker(sl()))
    ..registerFactory(
      () => StickersCubit(
        getPacks: sl(),
        importSticker: sl(),
        deleteSticker: sl(),
      ),
    );

  // ---------------------------------------------------------------- chat
  sl
    ..registerLazySingleton(
      () => MessageLocalDataSource(sl(), mediaDir: mediaStore.mediaDir.path),
    )
    ..registerLazySingleton(
      () => AttachmentLocalDataSource(sl(), mediaDir: mediaStore.mediaDir.path),
    )
    ..registerLazySingleton(() => ChatMeshDataSource(node: sl(), crypto: sl()))
    ..registerLazySingleton(() => MediaProcessor(sl()))
    ..registerLazySingleton<MediaPicker>(MediaPickerImpl.new)
    ..registerFactory<VoiceRecorder>(VoiceRecorderImpl.new)
    ..registerLazySingleton(
      () => FileTransferManager(
        remote: sl(),
        attachments: sl(),
        store: sl(),
        contacts: sl(),
        stats: sl(),
      ),
    )
    ..registerLazySingleton<ChatRepository>(
      () => ChatRepositoryImpl(
        local: sl(),
        attachments: sl(),
        remote: sl(),
        contacts: sl(),
        transfers: sl(),
        media: sl(),
        store: sl(),
      ),
    )
    ..registerLazySingleton(() => WatchConversation(sl()))
    ..registerLazySingleton(() => WatchConversationSummaries(sl()))
    ..registerLazySingleton(() => WatchIncomingMessages(sl()))
    ..registerLazySingleton(() => MarkConversationRead(sl()))
    ..registerLazySingleton(() => SendTextMessage(sl()))
    ..registerLazySingleton(() => SendSticker(sl()))
    ..registerLazySingleton(() => SendAttachment(sl()))
    ..registerFactory(() => ChatListCubit(watchSummaries: sl()))
    ..registerFactoryParam<ChatCubit, String, void>(
      (contactId, _) => ChatCubit(
        contactId: contactId,
        watchConversation: sl(),
        watchContacts: sl(),
        sendText: sl(),
        sendSticker: sl(),
        sendAttachment: sl(),
        markRead: sl(),
        picker: sl(),
        recorder: sl(),
        visibility: sl(),
      ),
    )
    ..registerLazySingleton(
      () => MessageNotifier(
        watchIncoming: sl(),
        getContact: sl(),
        visibility: sl(),
        notifications: sl(),
      ),
    );

  // ---------------------------------------------------------------- mesh
  sl
    ..registerLazySingleton<MeshRepository>(
      () => MeshRepositoryImpl(
        node: sl(),
        permissions: sl(),
        identity: sl(),
        crypto: sl(),
        background: sl(),
      ),
    )
    ..registerLazySingleton(() => StartMesh(sl()))
    ..registerLazySingleton(() => StopMesh(sl()))
    ..registerLazySingleton(() => WatchMeshStatus(sl()))
    ..registerFactory(
      () => MeshCubit(startMesh: sl(), stopMesh: sl(), watchStatus: sl()),
    );

  // ------------------------------------------------------------------ ai
  // Everything here is lazy and inert while AI is switched off (the
  // default): no model, no plugin, no AI packets. See docs/ai/PLAN.md.
  await _initAi();

  // Eagerly create the listeners on the mesh inbox, and resume transfers
  // that were in flight when the app was closed.
  sl<ContactRepository>();
  sl<ChatRepository>();
  await sl<FileTransferManager>().init();

  // Notifications for new messages, and battery management.
  await sl<NotificationService>().init();
  sl<MessageNotifier>().start();
  sl<MeshPowerController>().start();
  await sl<AiRuntime>().start();
}

Future<void> _initAi() async {
  final prefs = SharedPreferencesAsync();
  final support = await getApplicationSupportDirectory();
  sl
    ..registerSingleton<AiSettingsRepository>(await AiSettingsRepositoryImpl.load(prefs))
    ..registerLazySingleton<DeviceProbe>(DeviceProbeImpl.new)
    ..registerLazySingleton<ModelFilePicker>(ModelFilePickerImpl.new)
    ..registerLazySingleton(EdgeAiBootstrap.new)
    ..registerLazySingleton(
      () => ModelRepositoryImpl(
        modelsDir: Directory(p.join(support.path, 'models')),
        device: sl(),
        onDelete: (spec) => sl<AiRuntime>().beforeDelete(spec),
      ),
    )
    ..registerLazySingleton<ModelRepository>(() => sl<ModelRepositoryImpl>())
    ..registerLazySingleton<InferenceEngine>(
      () => EdgeAiInferenceEngine(bootstrap: sl(), pathOf: sl<ModelRepositoryImpl>().pathOf),
    )
    ..registerLazySingleton(
      () => InferenceScheduler(engine: sl(), activeModel: () => sl<AiRuntime>().localModel),
    )
    ..registerLazySingleton<VectorStore>(
      () => SqliteVectorStore(databasePath: p.join(support.path, 'knowledge_index.db')),
    )
    ..registerLazySingleton(
      () => KnowledgeRepositoryImpl(
        bundle: rootBundle,
        store: sl(),
        embedder: () => sl<AiRuntime>().openEmbedder(),
        prefs: prefs,
      ),
    )
    ..registerLazySingleton<KnowledgeRepository>(() => sl<KnowledgeRepositoryImpl>())
    ..registerLazySingleton<MetricsRepository>(() => MetricsRepositoryImpl(sl()))
    ..registerLazySingleton(() => MetricsSink(sl()))
    ..registerLazySingleton<AiMeshPort>(() => AiMeshDataSource(node: sl(), crypto: sl()))
    ..registerLazySingleton(CapabilityTable.new)
    ..registerLazySingleton(
      () => RemoteInferenceClient(port: sl(), providers: sl(), onMetric: sl<MetricsSink>().call),
    )
    ..registerLazySingleton(
      () => ProviderService(
        port: sl(),
        scheduler: sl(),
        model: () => sl<AiRuntime>().localModel,
        knowledge: sl<KnowledgeRepositoryImpl>(),
        device: sl(),
        capsInterval: () => sl<MeshNode>().powerProfile == PowerProfile.background
            ? AiConstants.capsBackgroundInterval
            : AiConstants.capsInterval,
        // Screen off: hold a short wake lock only while generating for
        // someone, so the answer isn't stalled by CPU sleep.
        onWorking: () {
          if (sl<MeshNode>().powerProfile == PowerProfile.background) {
            unawaited(sl<BackgroundService>().keepAwake(AiConstants.providerWakeLock));
          }
        },
        onMetric: sl<MetricsSink>().call,
      ),
    )
    ..registerLazySingleton(
      () => AiRuntime(
        settings: sl(),
        models: sl(),
        device: sl(),
        bootstrap: sl(),
        engine: sl(),
        scheduler: sl(),
        knowledge: sl(),
        port: sl(),
        providers: sl(),
        provider: sl(),
        client: sl(),
        contacts: sl<ContactRepository>().watchContacts(),
        foreground: sl<AppVisibility>().foregroundChanges,
        isForeground: () => sl<AppVisibility>().isForeground,
      ),
    )
    ..registerLazySingleton<NearbyAiRepository>(() => sl<AiRuntime>())
    ..registerLazySingleton(() => AssistantLocalDataSource(sl()))
    ..registerLazySingleton<AssistantRepository>(
      () => AssistantRepositoryImpl(
        local: sl(),
        scheduler: sl(),
        engine: sl(),
        knowledge: sl(),
        settings: sl(),
        remote: sl(),
        metrics: sl(),
        device: sl(),
        localModel: () => sl<AiRuntime>().localModel,
      ),
    )
    ..registerLazySingleton(() => ChatAssistService(scheduler: sl()))
    ..registerLazySingleton(
      () => BenchmarkRunner(
        scheduler: sl(),
        knowledge: sl(),
        remote: sl(),
        sink: sl(),
        device: sl(),
        localModel: () => sl<AiRuntime>().localModel,
      ),
    )
    ..registerFactory(
      () => AiSettingsCubit(
        settings: sl(),
        models: sl(),
        knowledge: sl(),
        nearby: sl(),
        picker: sl(),
      ),
    )
    ..registerFactory(() => AssistantCubit(repository: sl()))
    ..registerFactory(() => CatchUpCubit(sl()))
    ..registerFactory(() => SmartRepliesCubit(sl(), allowed: sl<AiRuntime>().smartRepliesAllowed))
    ..registerFactory(
      () => AiDebugCubit(metrics: sl(), benchmark: sl(), knowledge: sl(), node: sl()),
    );
}
