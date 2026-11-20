import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/usecase/usecase.dart';
import '../../domain/entities/user_identity.dart';
import '../../domain/usecases/identity_usecases.dart';

sealed class IdentityState extends Equatable {
  const IdentityState();
  @override
  List<Object?> get props => [];
}

class IdentityLoading extends IdentityState {
  const IdentityLoading();
}

/// First launch: show onboarding.
class IdentityMissing extends IdentityState {
  const IdentityMissing({this.error});
  final String? error;
  @override
  List<Object?> get props => [error];
}

class IdentityReady extends IdentityState {
  const IdentityReady(this.identity);
  final UserIdentity identity;
  @override
  List<Object?> get props => [identity];
}

class IdentityCubit extends Cubit<IdentityState> {
  IdentityCubit({
    required GetIdentity getIdentity,
    required CreateIdentity createIdentity,
  })  : _getIdentity = getIdentity,
        _createIdentity = createIdentity,
        super(const IdentityLoading());

  final GetIdentity _getIdentity;
  final CreateIdentity _createIdentity;

  Future<void> load() async {
    final result = await _getIdentity(const NoParams());
    emit(result.fold(
      (f) => IdentityMissing(error: f.message),
      (identity) =>
          identity == null ? const IdentityMissing() : IdentityReady(identity),
    ));
  }

  Future<void> create(String name) async {
    emit(const IdentityLoading());
    final result = await _createIdentity(name);
    emit(result.fold(
      (f) => IdentityMissing(error: f.message),
      IdentityReady.new,
    ));
  }
}
