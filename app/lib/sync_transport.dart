import 'desks.dart';
import 'dropbox_sync.dart';
import 'icloud.dart';
import 'src/rust/api/user.dart';

/// One full pull cycle across whatever transport is active (ADR 0014):
/// platform preparation (iCloud placeholder downloads), the Dropbox
/// mirror when connected, then the engine's own sync_now — followed by
/// pushing the own log back out. Never throws: sync trouble must not
/// disturb reading.
Future<List<String>> pullSync() async {
  try {
    final dir = syncDir();
    if (dir == null) return const [];
    await icloudPrepare(dir);
    final dropbox = activeDropbox;
    if (dropbox != null) {
      await dropbox.pullForeign();
    }
    // sync_now also self-heals offline writes into the own log, so the
    // push must come after it.
    final changed = syncNowKeepingDesks();
    if (dropbox != null) {
      await dropbox.pushOwn();
    }
    return changed;
  } catch (_) {
    return const [];
  }
}

/// Keys a pull changed that the desk has not taken up yet: a pull made
/// from the settings, where sync is connected, is one the desk does not
/// see. The desk takes them with its next pull ([takeSyncChanges]).
final Set<String> _unseenChanges = {};

/// The changed keys no one has taken up yet; they are handed out once.
Set<String> takeSyncChanges() {
  final taken = {..._unseenChanges};
  _unseenChanges.clear();
  return taken;
}

/// The engine's pull, with the one repair the desk list needs (ADR
/// 0014, amended).
///
/// The list of desks is one key, so of two lists the newer wins as a
/// whole. That is right for a rename or a new order, and wrong for two
/// lists that never knew each other: a device that ran before it was
/// connected brings a list of its own, and whichever was written last
/// made the other's desks vanish from every menu. The same happened to
/// desks made on two devices while both were offline.
///
/// So a pulled list that no longer names a desk this device listed
/// gets that desk back at its end — unless the desk was deleted, which
/// leaves its layout empty ([deleteDesk]). The repaired list is
/// written and travels on; a device that pulls it has nothing to add,
/// so the lists settle.
List<String> syncNowKeepingDesks() {
  final before = DeskRegistry.decode(userGet(key: 'desks') ?? '');
  final changed = syncNow();
  _unseenChanges.addAll(changed);
  if (before == null || !changed.contains('desks')) return changed;
  final pulled = DeskRegistry.decode(userGet(key: 'desks') ?? '');
  if (pulled == null) return changed;
  var kept = false;
  for (final desk in before.desks) {
    if (pulled.byId(desk.id) != null) continue;
    // A deleted desk has an empty layout; one never saved has none.
    if (userGet(key: 'desk/${desk.id}') == '') continue;
    pulled.desks.add(DeskInfo(id: desk.id, name: pulled.freeName(desk.name)));
    kept = true;
  }
  if (kept) userSet(key: 'desks', value: pulled.encode());
  return changed;
}
