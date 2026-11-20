import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../entities/contact.dart';
import '../repositories/contact_repository.dart';

class WatchContacts implements StreamUseCase<List<Contact>, NoParams> {
  const WatchContacts(this._repo);
  final ContactRepository _repo;

  @override
  Stream<List<Contact>> call(NoParams params) => _repo.watchContacts();
}

class GetContact implements UseCase<Contact, String> {
  const GetContact(this._repo);
  final ContactRepository _repo;

  @override
  Future<Result<Contact>> call(String id) => _repo.getContact(id);
}

class AddContactFromQr implements UseCase<Contact, String> {
  const AddContactFromQr(this._repo);
  final ContactRepository _repo;

  @override
  Future<Result<Contact>> call(String rawCard) =>
      _repo.addFromContactCard(rawCard);
}
