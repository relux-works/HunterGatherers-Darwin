package org.tundraclans.game;

import android.content.Context;
import android.content.Intent;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Process;
import android.os.RemoteException;

/** A user action admits one archive process. Activity recreation in that
 * process is safe. System recreation after its death requires another tap. */
final class ArchiveVisit extends Binder {
    private static final String EXTRA = "org.tundraclans.game.ARCHIVE_VISIT";
    private static final int CLAIM = IBinder.FIRST_CALL_TRANSACTION;
    private static final IBinder PROCESS_TOKEN = new Binder();
    private final Owner owner = new Owner();

    static final class Owner {
        private Object admitted;

        synchronized boolean claim(Object caller) {
            if (caller == null) return false;
            if (admitted == null) admitted = caller;
            return admitted.equals(caller);
        }
    }

    static Intent intent(Context context) {
        Bundle extras = new Bundle();
        extras.putBinder(EXTRA, new ArchiveVisit());
        return new Intent(context, LegacyActivity.class).putExtras(extras);
    }

    static boolean claim(Intent intent) {
        Bundle extras = intent.getExtras();
        IBinder permit = extras == null ? null : extras.getBinder(EXTRA);
        if (permit == null) return false;
        Parcel request = Parcel.obtain();
        Parcel response = Parcel.obtain();
        try {
            request.writeInterfaceToken(EXTRA);
            request.writeStrongBinder(PROCESS_TOKEN);
            if (!permit.transact(CLAIM, request, response, 0)) return false;
            response.readException();
            return response.readInt() == 1;
        } catch (RemoteException | RuntimeException unavailableOwner) {
            return false;
        } finally {
            request.recycle();
            response.recycle();
        }
    }

    @Override protected boolean onTransact(int code, Parcel request, Parcel response, int flags)
            throws RemoteException {
        if (code != CLAIM) return super.onTransact(code, request, response, flags);
        request.enforceInterface(EXTRA);
        // A fresh process has a distinct Binder identity even if Linux later
        // reuses a PID. No launch marker is written to the user's save data.
        boolean accepted = Binder.getCallingUid() == Process.myUid() && owner.claim(request.readStrongBinder());
        response.writeNoException();
        response.writeInt(accepted ? 1 : 0);
        return true;
    }
}
