import '../utils/result.dart';

/// Base class for one-shot use cases: `await useCase(params)`.
abstract interface class UseCase<T, P> {
  Future<Result<T>> call(P params);
}

/// Base class for use cases that expose a live stream.
abstract interface class StreamUseCase<T, P> {
  Stream<T> call(P params);
}

class NoParams {
  const NoParams();
}
