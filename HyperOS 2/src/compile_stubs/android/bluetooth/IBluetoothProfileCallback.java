package android.bluetooth;

import android.os.Binder;
import android.os.IBinder;
import android.os.RemoteException;

public interface IBluetoothProfileCallback {
    void getProfileReply(IBinder binder) throws RemoteException;

    abstract class Stub extends Binder implements IBluetoothProfileCallback {
        public Stub() {
        }

        public IBinder asBinder() {
            return this;
        }
    }
}
