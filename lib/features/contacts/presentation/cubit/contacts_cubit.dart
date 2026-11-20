import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/usecase/usecase.dart';
import '../../../../core/utils/result.dart';
import '../../domain/entities/contact.dart';
import '../../domain/usecases/contact_usecases.dart';

class ContactsState extends Equatable {
  const ContactsState({this.contacts = const [], this.loading = true});
  final List<Contact> contacts;
  final bool loading;

  @override
  List<Object?> get props => [contacts, loading];
}

class ContactsCubit extends Cubit<ContactsState> {
  ContactsCubit({
    required WatchContacts watchContacts,
    required AddContactFromQr addContactFromQr,
  })  : _addFromQr = addContactFromQr,
        super(const ContactsState()) {
    _sub = watchContacts(const NoParams()).listen(
      (list) => emit(ContactsState(contacts: list, loading: false)),
    );
  }

  final AddContactFromQr _addFromQr;
  late final StreamSubscription<List<Contact>> _sub;

  /// The list updates by itself through the stream; the result is returned
  /// so the scanner page can show success / error.
  Future<Result<Contact>> addFromQr(String raw) => _addFromQr(raw);

  @override
  Future<void> close() async {
    await _sub.cancel();
    return super.close();
  }
}
