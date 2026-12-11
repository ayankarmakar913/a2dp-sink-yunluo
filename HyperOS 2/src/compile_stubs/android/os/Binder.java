package android.os;

public class Binder implements IBinder {
    public boolean isBinderAlive() {
        return true;
    }

    public boolean pingBinder() {
        return true;
    }
}
