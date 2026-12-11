import android.bluetooth.IBluetoothProfileCallback;
import android.os.IBinder;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.lang.reflect.Constructor;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class A2dpHelperMain {
    private static final String TAG = "[helper-ex] ";
    private static final String UUID_A2DP_SOURCE_PREFIX = "0000110a";
    private static final String UUID_A2DP_SINK_PREFIX = "0000110b";

    private static final int PROFILE_HEADSET = 1;
    private static final int PROFILE_A2DP = 2;
    private static final int PROFILE_A2DP_SINK = 11;

    private static final int POLICY_IPC_ERROR = Integer.MIN_VALUE;
    private static final int POLICY_UNKNOWN = -1;
    private static final int POLICY_FORBIDDEN = 0;
    private static final int POLICY_ALLOWED = 100;

    private static final int MAJOR_COMPUTER = 0x0100;
    private static final int MAJOR_PHONE = 0x0200;
    private static final int MAJOR_AUDIO_VIDEO = 0x0400;

    private static final int ROLE_OTHER = 0;
    private static final int ROLE_SOURCE = 1; // Phone / PC sending audio to tablet
    private static final int ROLE_SINK = 2;   // Headphones / speakers receiving audio from tablet

    private static final int OWNER_NONE = 0;
    private static final int OWNER_SOURCE = 1;
    private static final int OWNER_SINK = 2;

    private static final int AUDIOFOCUS_GAIN = 1;
    private static final int STREAM_MUSIC = 3;

    private static final File GUARD_LOCKS_FILE = new File("/data/adb/a2dp_sink_yunluo.guard_locks");
    private static final File CONNECTED_FILE = new File("/data/local/tmp/a2dp_sink_yunluo.connected");

    private static volatile Object sSystemContext;
    private static volatile Object sAdapter;
    private static volatile Object sAttributionSource;
    private static volatile boolean sLooperStarted = false;
    private static final Object sInitLock = new Object();

    private static volatile Object sA2dpIface;
    private static volatile Object sHeadsetIface;
    private static volatile Object sA2dpSinkIface;
    private static volatile IBinder sA2dpBinder;
    private static volatile IBinder sHeadsetBinder;
    private static volatile IBinder sA2dpSinkBinder;
    private static volatile Object sProxyAdapterRef;
    private static final Object sProxyLock = new Object();

    private static final Object sFocusResetLock = new Object();
    private static volatile long sLastFocusResetMs = 0L;
    private static volatile int sZeroConnWithStaleFocusCount = 0;

    private static final Object sGuardWakeLock = new Object();
    private static final Object sLockStoreSync = new Object();
    private static final Map<String, Integer> sGuardLocks = new HashMap<String, Integer>();
    private static volatile boolean sLocksLoaded = false;
    private static volatile int sConcurrentOwner = OWNER_NONE;
    private static volatile String sActiveSourceOwnerAddr = null;
    private static volatile String sLastConnectedSummary = null;

    private static final Pattern CONN_CHANGE_PATTERN = Pattern.compile("Connection state changed:\\s*([A-Za-z0-9_]+)->([A-Za-z0-9_]+)");
    private static final Pattern LOG_MAC_PATTERN = Pattern.compile("([0-9A-Za-z*]{2}(?::[0-9A-Za-z*]{2}){5})");
    private static final Map<String, Long> sChimeDebounce = new ConcurrentHashMap<String, Long>();
    private static final ExecutorService sChimeExecutor = Executors.newSingleThreadExecutor();
    private static volatile Method sPlayChimeMethod = null;

    private static void log(String msg) {
        String ts = new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(new Date());
        System.out.println("[" + ts + "] " + TAG + msg);
        System.out.flush();
    }

    private static String unwrap(Throwable t) {
        Throwable c = (t != null && t.getCause() != null) ? t.getCause() : t;
        return String.valueOf(c);
    }

    private static void initSystemContextOnCurrentThread() {
        try {
            Class<?> bfi = Class.forName("android.bluetooth.BluetoothFrameworkInitializer");
            if (bfi.getMethod("getBluetoothServiceManager").invoke(null) == null) {
                Class<?> bsmCls = Class.forName("android.os.BluetoothServiceManager");
                Constructor<?> ctor = bsmCls.getDeclaredConstructor();
                ctor.setAccessible(true);
                bfi.getMethod("setBluetoothServiceManager", bsmCls).invoke(null, ctor.newInstance());
            }
        } catch (Throwable ignored) {
        }
        try {
            Class<?> atCls = Class.forName("android.app.ActivityThread");
            Object at = atCls.getMethod("currentActivityThread").invoke(null);
            if (at == null) {
                at = atCls.getMethod("systemMain").invoke(null);
            }
            if (at != null) {
                sSystemContext = atCls.getMethod("getSystemContext").invoke(at);
            }
        } catch (Throwable t) {
            log("init context error: " + unwrap(t));
        }
    }

    private static void ensureMainLooperAndContext() {
        synchronized (sInitLock) {
            if (!sLooperStarted) {
                sLooperStarted = true;
                final CountDownLatch latch = new CountDownLatch(1);
                Thread looperThread = new Thread(new Runnable() {
                    @Override
                    public void run() {
                        try {
                            Class<?> looperCls = Class.forName("android.os.Looper");
                            Method getMain = looperCls.getMethod("getMainLooper");
                            if (getMain.invoke(null) == null) {
                                looperCls.getMethod("prepareMainLooper").invoke(null);
                            } else if (looperCls.getMethod("myLooper").invoke(null) == null) {
                                looperCls.getMethod("prepare").invoke(null);
                            }
                            initSystemContextOnCurrentThread();
                            Object myLooper = looperCls.getMethod("myLooper").invoke(null);
                            latch.countDown();
                            if (myLooper != null) {
                                looperCls.getMethod("loop").invoke(null);
                            }
                            return;
                        } catch (Throwable t) {
                            log("looper init error: " + unwrap(t));
                        }
                        latch.countDown();
                    }
                }, "helper-main-looper");
                looperThread.setDaemon(true);
                looperThread.start();
                try {
                    latch.await(2500, TimeUnit.MILLISECONDS);
                } catch (InterruptedException ignored) {
                }
            }

            if (sSystemContext == null) {
                try {
                    Class<?> looperCls = Class.forName("android.os.Looper");
                    if (looperCls.getMethod("myLooper").invoke(null) == null) {
                        looperCls.getMethod("prepare").invoke(null);
                    }
                } catch (Throwable ignored) {
                }
                initSystemContextOnCurrentThread();
            }
        }
    }

    private static int myUid() {
        try {
            Class<?> p = Class.forName("android.os.Process");
            return ((Integer) p.getMethod("myUid").invoke(null)).intValue();
        } catch (Throwable ignored) {
            return 0;
        }
    }

    private static Object createAttributionSource() {
        try {
            int uid = myUid();
            String pkg = (uid == 2000) ? "com.android.shell" : "android";
            Class<?> builderCls = Class.forName("android.content.AttributionSource$Builder");
            Object b = builderCls.getConstructor(int.class).newInstance(uid);
            builderCls.getMethod("setPackageName", String.class).invoke(b, pkg);
            return builderCls.getMethod("build").invoke(b);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static Object getOrCreateAttributionSource() {
        if (sAttributionSource != null) return sAttributionSource;
        sAttributionSource = createAttributionSource();
        return sAttributionSource;
    }

    private static synchronized Object getAdapter() {
        if (sAdapter != null) return sAdapter;
        ensureMainLooperAndContext();
        try {
            Class<?> baCls = Class.forName("android.bluetooth.BluetoothAdapter");
            Class<?> smCls = Class.forName("android.os.ServiceManager");
            Object binder = smCls.getMethod("getService", String.class).invoke(null, "bluetooth_manager");
            if (binder != null) {
                Class<?> ibmCls = Class.forName("android.bluetooth.IBluetoothManager");
                Class<?> stubCls = Class.forName("android.bluetooth.IBluetoothManager$Stub");
                Class<?> ibinderCls = Class.forName("android.os.IBinder");
                Object mgr = stubCls.getMethod("asInterface", ibinderCls).invoke(null, binder);
                Object attr = getOrCreateAttributionSource();
                Class<?> ctxCls = Class.forName("android.content.Context");
                Class<?> attrCls = Class.forName("android.content.AttributionSource");
                if (sSystemContext != null && attr != null) {
                    try {
                        Constructor<?> c = baCls.getDeclaredConstructor(ibmCls, ctxCls, attrCls);
                        c.setAccessible(true);
                        sAdapter = c.newInstance(mgr, sSystemContext, attr);
                    } catch (NoSuchMethodException ignored) {
                    }
                }
                if (sAdapter == null && attr != null) {
                    try {
                        Constructor<?> c = baCls.getDeclaredConstructor(ibmCls, attrCls);
                        c.setAccessible(true);
                        sAdapter = c.newInstance(mgr, attr);
                    } catch (NoSuchMethodException ignored) {
                    }
                }
                if (sAdapter == null && sSystemContext != null) {
                    try {
                        Constructor<?> c = baCls.getDeclaredConstructor(ibmCls, ctxCls);
                        c.setAccessible(true);
                        sAdapter = c.newInstance(mgr, sSystemContext);
                    } catch (NoSuchMethodException ignored) {
                    }
                }
            }
            if (sAdapter == null) {
                sAdapter = baCls.getMethod("getDefaultAdapter").invoke(null);
            }
        } catch (Throwable t) {
            log("getAdapter error: " + unwrap(t));
        }
        return sAdapter;
    }

    private static boolean isBtEnabled(Object adapter) {
        if (adapter == null) return false;
        try {
            return Boolean.TRUE.equals(adapter.getClass().getMethod("isEnabled").invoke(adapter));
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static int getScanMode() {
        Object adapter = getAdapter();
        if (adapter == null) return -1;
        try {
            Object res = adapter.getClass().getMethod("getScanMode").invoke(adapter);
            return (res instanceof Integer) ? ((Integer) res).intValue() : -1;
        } catch (Throwable ignored) {
            return -1;
        }
    }

    private static boolean setScanMode(int mode) {
        Object adapter = getAdapter();
        if (adapter == null) return false;
        try {
            Method m = adapter.getClass().getMethod("setScanMode", int.class);
            Object r = m.invoke(adapter, mode);
            if (r instanceof Integer) return ((Integer) r).intValue() == 0;
            if (r instanceof Boolean) return ((Boolean) r).booleanValue();
            return true;
        } catch (Throwable ignored) {
        }
        for (Method m : adapter.getClass().getMethods()) {
            if (!"setScanMode".equals(m.getName())) continue;
            Class<?>[] pt = m.getParameterTypes();
            try {
                if (pt.length == 2 && pt[0] == int.class && pt[1] == int.class) {
                    Object r = m.invoke(adapter, mode, 0);
                    return !(r instanceof Boolean) || ((Boolean) r).booleanValue();
                }
                if (pt.length == 2 && pt[0] == int.class && pt[1] == long.class) {
                    Object r = m.invoke(adapter, mode, 0L);
                    return !(r instanceof Boolean) || ((Boolean) r).booleanValue();
                }
            } catch (Throwable ignored) {
            }
        }
        return false;
    }

    private static String runCommand(String... cmd) {
        Process p = null;
        StringBuilder sb = new StringBuilder();
        try {
            p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
            BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
            String line;
            while ((line = br.readLine()) != null) {
                sb.append(line).append('\n');
            }
            p.waitFor(5, TimeUnit.SECONDS);
        } catch (Throwable t) {
            log("cmd error (" + Arrays.toString(cmd) + "): " + t);
        } finally {
            if (p != null) {
                try { p.destroy(); } catch (Throwable ignored) {}
            }
        }
        return sb.toString();
    }

    private static Object getBluetoothService(Object adapter) {
        if (adapter == null) return null;
        try {
            Method gbs = adapter.getClass().getDeclaredMethod("getBluetoothService");
            gbs.setAccessible(true);
            return gbs.invoke(adapter);
        } catch (Throwable t) {
            log("getBluetoothService failed: " + unwrap(t));
            return null;
        }
    }

    private static boolean isBinderAliveSafe(IBinder b) {
        if (b == null) return false;
        try {
            return b.isBinderAlive();
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static Object asProfileInterface(int profile, IBinder binder) {
        if (binder == null) return null;
        try {
            String stubName;
            if (profile == PROFILE_A2DP) {
                stubName = "android.bluetooth.IBluetoothA2dp$Stub";
            } else if (profile == PROFILE_HEADSET) {
                stubName = "android.bluetooth.IBluetoothHeadset$Stub";
            } else if (profile == PROFILE_A2DP_SINK) {
                stubName = "android.bluetooth.IBluetoothA2dpSink$Stub";
            } else {
                return null;
            }
            Class<?> stubCls = Class.forName(stubName);
            return stubCls.getMethod("asInterface", Class.forName("android.os.IBinder")).invoke(null, binder);
        } catch (Throwable t) {
            log("asProfileInterface(" + profile + ") failed: " + unwrap(t));
            return null;
        }
    }

    private static void clearProxies() {
        sA2dpIface = null;
        sHeadsetIface = null;
        sA2dpSinkIface = null;
        sA2dpBinder = null;
        sHeadsetBinder = null;
        sA2dpSinkBinder = null;
        sProxyAdapterRef = null;
    }

    private static void ensureProxies(Object adapter, Object ibt, boolean wantA2dp, boolean wantHfp, boolean wantSink) {
        synchronized (sProxyLock) {
            if (!isBtEnabled(adapter) || ibt == null) {
                clearProxies();
                return;
            }
            if (sProxyAdapterRef != adapter) {
                clearProxies();
                sProxyAdapterRef = adapter;
            }
            if (!isBinderAliveSafe(sA2dpBinder)) {
                sA2dpBinder = null;
                sA2dpIface = null;
            }
            if (!isBinderAliveSafe(sHeadsetBinder)) {
                sHeadsetBinder = null;
                sHeadsetIface = null;
            }
            if (!isBinderAliveSafe(sA2dpSinkBinder)) {
                sA2dpSinkBinder = null;
                sA2dpSinkIface = null;
            }

            boolean fetchA2dp = wantA2dp && sA2dpIface == null;
            boolean fetchHfp = wantHfp && sHeadsetIface == null;
            boolean fetchSink = wantSink && sA2dpSinkIface == null;
            int count = (fetchA2dp ? 1 : 0) + (fetchHfp ? 1 : 0) + (fetchSink ? 1 : 0);
            if (count == 0) return;

            try {
                Method gpo = ibt.getClass().getMethod(
                        "getProfileOneway",
                        int.class,
                        Class.forName("android.bluetooth.IBluetoothProfileCallback"));
                final CountDownLatch latch = new CountDownLatch(count);
                final IBinder[] a2dpOut = new IBinder[1];
                final IBinder[] hfpOut = new IBinder[1];
                final IBinder[] sinkOut = new IBinder[1];

                if (fetchA2dp) {
                    gpo.invoke(ibt, PROFILE_A2DP, new IBluetoothProfileCallback.Stub() {
                        @Override
                        public void getProfileReply(IBinder binder) {
                            a2dpOut[0] = binder;
                            latch.countDown();
                        }
                    });
                }
                if (fetchHfp) {
                    gpo.invoke(ibt, PROFILE_HEADSET, new IBluetoothProfileCallback.Stub() {
                        @Override
                        public void getProfileReply(IBinder binder) {
                            hfpOut[0] = binder;
                            latch.countDown();
                        }
                    });
                }
                if (fetchSink) {
                    gpo.invoke(ibt, PROFILE_A2DP_SINK, new IBluetoothProfileCallback.Stub() {
                        @Override
                        public void getProfileReply(IBinder binder) {
                            sinkOut[0] = binder;
                            latch.countDown();
                        }
                    });
                }
                latch.await(1000, TimeUnit.MILLISECONDS);
                if (fetchA2dp && a2dpOut[0] != null) {
                    Object iface = asProfileInterface(PROFILE_A2DP, a2dpOut[0]);
                    if (iface != null) {
                        sA2dpBinder = a2dpOut[0];
                        sA2dpIface = iface;
                    }
                }
                if (fetchHfp && hfpOut[0] != null) {
                    Object iface = asProfileInterface(PROFILE_HEADSET, hfpOut[0]);
                    if (iface != null) {
                        sHeadsetBinder = hfpOut[0];
                        sHeadsetIface = iface;
                    }
                }
                if (fetchSink && sinkOut[0] != null) {
                    Object iface = asProfileInterface(PROFILE_A2DP_SINK, sinkOut[0]);
                    if (iface != null) {
                        sA2dpSinkBinder = sinkOut[0];
                        sA2dpSinkIface = iface;
                    }
                }
            } catch (Throwable t) {
                log("ensureProxies error: " + unwrap(t));
            }
        }
    }

    private static boolean isDeadBinderThrowable(Throwable t) {
        for (Throwable cur = t; cur != null; cur = cur.getCause()) {
            String cls = cur.getClass().getName();
            if ("android.os.DeadObjectException".equals(cls)
                    || "android.os.DeadSystemException".equals(cls)) {
                return true;
            }
            String msg = cur.getMessage();
            if (msg != null && (msg.contains("DeadObjectException") || msg.contains("DeadSystemException"))) {
                return true;
            }
        }
        return false;
    }

    private static void invalidateProxiesIfDead(Throwable t) {
        if (isDeadBinderThrowable(t)) {
            synchronized (sProxyLock) {
                clearProxies();
            }
        }
    }

    private static int getProfileConnectionState(Object ibt, int profile) {
        Object attr = getOrCreateAttributionSource();
        if (ibt == null || attr == null) return -1;
        try {
            return ((Integer) ibt.getClass()
                    .getMethod("getProfileConnectionState", int.class, attr.getClass())
                    .invoke(ibt, profile, attr)).intValue();
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
            return -1;
        }
    }

    @SuppressWarnings("unchecked")
    private static List<Object> getDevicesMatchingStates(Object iface, int[] states) {
        Object attr = getOrCreateAttributionSource();
        if (iface == null || attr == null) return null;
        try {
            return (List<Object>) iface.getClass()
                    .getMethod("getDevicesMatchingConnectionStates", int[].class, attr.getClass())
                    .invoke(iface, states, attr);
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
            return null;
        }
    }

    private static int getDevConnectionState(Object iface, Object device) {
        Object attr = getOrCreateAttributionSource();
        if (iface == null || device == null || attr == null) return 0;
        try {
            return ((Integer) iface.getClass()
                    .getMethod("getConnectionState", device.getClass(), attr.getClass())
                    .invoke(iface, device, attr)).intValue();
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
            return 0;
        }
    }

    private static int getDevConnectionPolicy(Object iface, Object device) {
        Object attr = getOrCreateAttributionSource();
        if (iface == null || device == null || attr == null) return POLICY_IPC_ERROR;
        try {
            return ((Integer) iface.getClass()
                    .getMethod("getConnectionPolicy", device.getClass(), attr.getClass())
                    .invoke(iface, device, attr)).intValue();
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
            return POLICY_IPC_ERROR;
        }
    }

    private static boolean setDevConnectionPolicy(Object iface, Object device, int policy) {
        Object attr = getOrCreateAttributionSource();
        if (iface == null || device == null || attr == null) return false;
        try {
            Object ok = iface.getClass()
                    .getMethod("setConnectionPolicy", device.getClass(), int.class, attr.getClass())
                    .invoke(iface, device, policy, attr);
            return Boolean.TRUE.equals(ok);
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
            log("setConnectionPolicy(" + policy + ") failed: " + unwrap(t));
            return false;
        }
    }

    private static void disconnectAllProfiles(Object ibt, Object device) {
        Object attr = getOrCreateAttributionSource();
        if (ibt == null || device == null || attr == null) return;
        try {
            ibt.getClass()
                    .getMethod("disconnectAllEnabledProfiles", device.getClass(), attr.getClass())
                    .invoke(ibt, device, attr);
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
        }
    }

    private static String getDevAddress(Object dev) {
        try {
            return String.valueOf(dev.getClass().getMethod("getAddress").invoke(dev)).toUpperCase(Locale.US);
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static String getDevName(Object dev) {
        try {
            Object raw = dev.getClass().getMethod("getName").invoke(dev);
            if (raw == null) return "";
            String s = String.valueOf(raw).replaceAll("[\\r\\n\\t,]+", " ").trim();
            return "null".equalsIgnoreCase(s) ? "" : s;
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static void writeConnectedSummary(String summary) {
        String norm = (summary == null || summary.trim().isEmpty()) ? "none" : summary.trim();
        if (norm.equals(sLastConnectedSummary)) return;
        sLastConnectedSummary = norm;
        FileOutputStream fos = null;
        try {
            File parent = CONNECTED_FILE.getParentFile();
            if (parent != null && !parent.exists()) parent.mkdirs();
            File tmp = new File(CONNECTED_FILE.getPath() + ".tmp");
            fos = new FileOutputStream(tmp);
            fos.write((norm + "\n").getBytes("UTF-8"));
            fos.flush();
            fos.close();
            fos = null;
            tmp.setReadable(true, false);
            tmp.renameTo(CONNECTED_FILE);
            CONNECTED_FILE.setReadable(true, false);
        } catch (Throwable ignored) {
        } finally {
            if (fos != null) {
                try { fos.close(); } catch (Throwable ignored) {}
            }
        }
    }

    // Returns {sawSection (1/0), activeOrConnectingCount} from Android 17 dumpsys bluetooth_manager.
    private static int[] inspectDumpsysSinkSection() {
        String out = runCommand("dumpsys", "bluetooth_manager");
        boolean sawSection = false;
        int active = 0;
        for (String line : out.split("\n")) {
            String trimmed = line.trim();
            if (trimmed.startsWith("Profile: A2dpSinkService")) {
                sawSection = true;
                continue;
            }
            if (!sawSection) continue;
            if (trimmed.startsWith("Profile:") || trimmed.startsWith("AdapterProperties")) {
                break;
            }
            String low = trimmed.toLowerCase(Locale.US);
            if (low.startsWith("active device =")) {
                if (!low.endsWith("= null") && !low.endsWith("= none")) {
                    active++;
                }
            } else if ((low.contains("a2dpsinkstatemachine") || low.contains("statemachine"))
                    && (low.contains("state=connected") || low.contains("state=connecting")
                    || low.contains("state=disconnecting") || low.contains("state = connected")
                    || low.contains("state = connecting") || low.contains("state = disconnecting"))) {
                active++;
            }
        }
        return new int[]{sawSection ? 1 : 0, active};
    }

    private static boolean isAnySinkPeerActiveOrUnknown() {
        Object adapter = getAdapter();
        if (!isBtEnabled(adapter)) return true;
        Object ibt = getBluetoothService(adapter);
        if (ibt == null) return true;

        int profState = getProfileConnectionState(ibt, PROFILE_A2DP_SINK);
        if (profState != 0) return true;

        ensureProxies(adapter, ibt, false, false, true);
        if (sA2dpSinkIface == null) return true;
        List<Object> activeDevs = getDevicesMatchingStates(sA2dpSinkIface, new int[]{1, 2, 3});
        if (activeDevs == null || !activeDevs.isEmpty()) return true;

        int[] dump = inspectDumpsysSinkSection();
        if (dump[0] == 0 || dump[1] > 0) return true;
        return false;
    }

    private static boolean hasStaleBtSinkAudioFocus() {
        String out = runCommand("dumpsys", "audio");
        boolean inStack = false;
        for (String line : out.split("\n")) {
            if (line.contains("Audio Focus stack entries")) {
                inStack = true;
                continue;
            }
            if (!inStack) continue;
            if (line.contains("No external focus policy") || line.contains("focus commands")) {
                break;
            }
            if (line.contains("pack: com.android.bluetooth")
                    && (line.contains("A2dpSinkStreamHandler") || line.contains("a2dpsink"))) {
                return true;
            }
        }
        return false;
    }

    private static boolean pulseClearBtAudioFocus() {
        ensureMainLooperAndContext();
        if (sSystemContext == null) {
            log("focus reset skipped: no system context");
            return false;
        }
        try {
            Object audioMgr = sSystemContext.getClass().getMethod("getSystemService", String.class)
                    .invoke(sSystemContext, "audio");
            if (audioMgr == null) {
                log("focus reset skipped: no AudioManager");
                return false;
            }
            Class<?> listenerCls = Class.forName("android.media.AudioManager$OnAudioFocusChangeListener");
            Object listener = Proxy.newProxyInstance(
                    listenerCls.getClassLoader(),
                    new Class<?>[]{listenerCls},
                    new InvocationHandler() {
                        @Override
                        public Object invoke(Object proxy, Method method, Object[] args) {
                            return null;
                        }
                    });
            Method reqMethod = audioMgr.getClass().getMethod(
                    "requestAudioFocus", listenerCls, int.class, int.class);
            Method abandonMethod = audioMgr.getClass().getMethod(
                    "abandonAudioFocus", listenerCls);
            Object rc = reqMethod.invoke(audioMgr, listener, STREAM_MUSIC, AUDIOFOCUS_GAIN);
            try {
                Thread.sleep(90);
            } catch (InterruptedException ignored) {
            }
            abandonMethod.invoke(audioMgr, listener);
            log("cleared stale A2dpSink audio focus on disconnect (rc=" + rc + ")");
            return true;
        } catch (Throwable t) {
            log("focus reset failed: " + unwrap(t));
            return false;
        }
    }

    private static void maybeResetStaleSinkFocus(boolean forceCheck) {
        synchronized (sFocusResetLock) {
            long now = System.currentTimeMillis();
            if (!forceCheck && (now - sLastFocusResetMs) < 1500L) {
                return;
            }
            if (isAnySinkPeerActiveOrUnknown()) {
                sZeroConnWithStaleFocusCount = 0;
                return;
            }
            if (!hasStaleBtSinkAudioFocus()) {
                sZeroConnWithStaleFocusCount = 0;
                return;
            }
            // Re-verify immediately after a brief pause before touching AudioFocus.
            if (!forceCheck) {
                sZeroConnWithStaleFocusCount++;
                if (sZeroConnWithStaleFocusCount < 2) {
                    return;
                }
            } else {
                try { Thread.sleep(150); } catch (InterruptedException ignored) {}
                if (isAnySinkPeerActiveOrUnknown() || !hasStaleBtSinkAudioFocus()) {
                    return;
                }
            }
            sLastFocusResetMs = System.currentTimeMillis();
            sZeroConnWithStaleFocusCount = 0;
            pulseClearBtAudioFocus();
        }
    }

    private static void loadGuardLocksIfNeeded() {
        synchronized (sLockStoreSync) {
            if (sLocksLoaded) return;
            sLocksLoaded = true;
            if (!GUARD_LOCKS_FILE.exists()) return;
            Properties p = new Properties();
            FileInputStream fis = null;
            try {
                fis = new FileInputStream(GUARD_LOCKS_FILE);
                p.load(fis);
                for (String key : p.stringPropertyNames()) {
                    try {
                        sGuardLocks.put(key, Integer.valueOf(Integer.parseInt(p.getProperty(key))));
                    } catch (NumberFormatException ignored) {
                    }
                }
            } catch (Throwable t) {
                log("load guard locks error: " + t);
            } finally {
                if (fis != null) {
                    try { fis.close(); } catch (Throwable ignored) {}
                }
            }
        }
    }

    private static void saveGuardLocksLocked() {
        if (sGuardLocks.isEmpty()) {
            try { GUARD_LOCKS_FILE.delete(); } catch (Throwable ignored) {}
            return;
        }
        File parent = GUARD_LOCKS_FILE.getParentFile();
        if (parent != null && !parent.exists()) {
            parent.mkdirs();
        }
        File tmp = new File(GUARD_LOCKS_FILE.getPath() + ".tmp");
        Properties p = new Properties();
        for (Map.Entry<String, Integer> e : sGuardLocks.entrySet()) {
            p.setProperty(e.getKey(), String.valueOf(e.getValue()));
        }
        FileOutputStream fos = null;
        try {
            fos = new FileOutputStream(tmp);
            p.store(fos, "a2dp_sink_yunluo guard locks");
            fos.flush();
            fos.close();
            fos = null;
            tmp.renameTo(GUARD_LOCKS_FILE);
        } catch (Throwable t) {
            log("save guard locks error: " + t);
        } finally {
            if (fos != null) {
                try { fos.close(); } catch (Throwable ignored) {}
            }
        }
    }

    private static String lockKey(String addr, int profile) {
        return addr.toUpperCase(Locale.US) + "|" + profile;
    }

    private static String profileLabel(int profile) {
        if (profile == PROFILE_A2DP) return "A2DP";
        if (profile == PROFILE_HEADSET) return "HEADSET";
        if (profile == PROFILE_A2DP_SINK) return "A2DP_SINK";
        return "PROFILE_" + profile;
    }

    private static void forbidDeviceProfile(Object ibt, Object iface, int profile, Object dev, String addr) {
        if (iface == null || dev == null) return;
        loadGuardLocksIfNeeded();
        String key = lockKey(addr, profile);
        String label = profileLabel(profile);

        int curPol = getDevConnectionPolicy(iface, dev);
        if (curPol == POLICY_IPC_ERROR) return;
        if (curPol != POLICY_FORBIDDEN) {
            boolean ok = setDevConnectionPolicy(iface, dev, POLICY_FORBIDDEN);
            if (ok) {
                synchronized (sLockStoreSync) {
                    if (!sGuardLocks.containsKey(key)) {
                        sGuardLocks.put(key, Integer.valueOf(curPol));
                        saveGuardLocksLocked();
                    }
                }
            }
            log("guard: FORBID " + label + " for " + addr + " (was " + curPol + ", ok=" + ok + ")");
        }
        int state = getDevConnectionState(iface, dev);
        if (state != 0) {
            if (curPol == POLICY_FORBIDDEN) {
                // Re-trigger profile disconnect and drop any lingering enabled profiles on this blocked device.
                setDevConnectionPolicy(iface, dev, POLICY_FORBIDDEN);
            }
            disconnectAllProfiles(ibt, dev);
            log("guard: disconnected " + label + " for " + addr + " (state=" + state + ")");
        }
    }

    private static boolean allowDeviceProfile(Object iface, int profile, Object dev, String addr) {
        if (iface == null || dev == null) return false;
        loadGuardLocksIfNeeded();
        String key = lockKey(addr, profile);
        Integer saved;
        synchronized (sLockStoreSync) {
            saved = sGuardLocks.get(key);
        }

        boolean restoredAllowedFromIdle = false;
        int curPol = getDevConnectionPolicy(iface, dev);
        if (curPol == POLICY_IPC_ERROR) return false;
        if (curPol == POLICY_FORBIDDEN) {
            int curState = getDevConnectionState(iface, dev);
            int fallbackPol = (profile == PROFILE_A2DP_SINK) ? POLICY_UNKNOWN : POLICY_ALLOWED;
            int restorePol = (saved != null && (saved.intValue() == POLICY_ALLOWED || saved.intValue() == POLICY_UNKNOWN))
                    ? saved.intValue() : fallbackPol;
            boolean ok = setDevConnectionPolicy(iface, dev, restorePol);
            log("guard: ALLOW " + profileLabel(profile) + " for " + addr
                    + " (restored=" + restorePol + (saved == null ? ", recovered" : "") + ", ok=" + ok + ")");
            if (!ok) return false;
            if (restorePol == POLICY_ALLOWED && curState == 0) {
                restoredAllowedFromIdle = true;
            }
        } else if (saved == null) {
            return false;
        }
        synchronized (sLockStoreSync) {
            if (sGuardLocks.remove(key) != null) {
                saveGuardLocksLocked();
            }
        }
        return restoredAllowedFromIdle;
    }

    private static int classifyDeviceRole(Object device, Set<String> activeSourcePeers, Set<String> activeSinkDevices) {
        String addr = getDevAddress(device);
        if (activeSourcePeers.contains(addr)) return ROLE_SOURCE;
        if (activeSinkDevices.contains(addr)) return ROLE_SINK;

        boolean hasSinkUuid = false;
        boolean hasSourceUuid = false;
        try {
            Object[] uuids = (Object[]) device.getClass().getMethod("getUuids").invoke(device);
            if (uuids != null) {
                for (Object u : uuids) {
                    String s = String.valueOf(u).toLowerCase(Locale.US);
                    if (s.startsWith(UUID_A2DP_SINK_PREFIX)) {
                        hasSinkUuid = true;
                    } else if (s.startsWith(UUID_A2DP_SOURCE_PREFIX)) {
                        hasSourceUuid = true;
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        if (hasSinkUuid) return ROLE_SINK;
        if (hasSourceUuid) return ROLE_SOURCE;

        try {
            Object btClass = device.getClass().getMethod("getBluetoothClass").invoke(device);
            if (btClass != null) {
                int major = ((Integer) btClass.getClass().getMethod("getMajorDeviceClass").invoke(btClass)).intValue();
                if (major == MAJOR_PHONE || major == MAJOR_COMPUTER) return ROLE_SOURCE;
                if (major == MAJOR_AUDIO_VIDEO) return ROLE_SINK;
            }
        } catch (Throwable ignored) {
        }
        return ROLE_OTHER;
    }

    private static Set<String> collectActiveAddrs(Object iface, int[] states) {
        List<Object> list = getDevicesMatchingStates(iface, states);
        if (list == null || list.isEmpty()) return Collections.emptySet();
        Set<String> set = new HashSet<String>();
        for (Object dev : list) {
            if (dev != null) set.add(getDevAddress(dev));
        }
        return set;
    }

    private static void enforceModeIsolation(String mode) {
        Object adapter = getAdapter();
        if (!isBtEnabled(adapter)) {
            synchronized (sProxyLock) {
                clearProxies();
            }
            sConcurrentOwner = OWNER_NONE;
            sActiveSourceOwnerAddr = null;
            writeConnectedSummary("none");
            return;
        }
        Object ibt = getBluetoothService(adapter);
        if (ibt == null) return;

        boolean isSourceMode = "source".equals(mode);
        boolean isSinkMode = "sink".equals(mode);
        boolean isConcMode = "concurrent".equals(mode);
        if (!isSourceMode && !isSinkMode && !isConcMode) return;

        ensureProxies(adapter, ibt,
                isSourceMode || isConcMode,
                true,
                isSinkMode || isConcMode);

        try {
            Collection<?> bonded = (Collection<?>) adapter.getClass().getMethod("getBondedDevices").invoke(adapter);
            if (bonded == null) return;

            int[] activeStates = new int[]{1, 2};
            int[] connectedStates = new int[]{2};
            Set<String> activeSourcePeers = (sA2dpSinkIface != null)
                    ? collectActiveAddrs(sA2dpSinkIface, activeStates)
                    : Collections.<String>emptySet();
            Set<String> activeA2dpSinks = (sA2dpIface != null)
                    ? collectActiveAddrs(sA2dpIface, activeStates)
                    : Collections.<String>emptySet();
            Set<String> connSourcePeers = ((isSinkMode || isConcMode) && sA2dpSinkIface != null)
                    ? collectActiveAddrs(sA2dpSinkIface, connectedStates)
                    : Collections.<String>emptySet();
            Set<String> connA2dpSinks = ((isSourceMode || isConcMode) && sA2dpIface != null)
                    ? collectActiveAddrs(sA2dpIface, connectedStates)
                    : Collections.<String>emptySet();
            Set<String> connHfpDevs = ((isSourceMode || isConcMode) && sHeadsetIface != null)
                    ? collectActiveAddrs(sHeadsetIface, connectedStates)
                    : Collections.<String>emptySet();

            Map<String, Integer> roles = new HashMap<String, Integer>();
            boolean sourceSideActive = !connSourcePeers.isEmpty();
            boolean sinkSideActive = false;
            StringBuilder connectedSb = new StringBuilder();

            for (Object dev : bonded) {
                if (dev == null) continue;
                String addr = getDevAddress(dev);
                int role = classifyDeviceRole(dev, activeSourcePeers, activeA2dpSinks);
                roles.put(addr, Integer.valueOf(role));
                boolean isConnSink = connA2dpSinks.contains(addr) || connHfpDevs.contains(addr);
                boolean isConnSource = connSourcePeers.contains(addr);
                if (isConcMode && role == ROLE_SINK && isConnSink) {
                    sinkSideActive = true;
                }
                if (isConnSource || isConnSink) {
                    if (connectedSb.length() > 0) connectedSb.append(", ");
                    String nm = getDevName(dev);
                    connectedSb.append(nm.isEmpty() ? addr : (nm + " (" + addr + ")"));
                }
            }
            writeConnectedSummary(connectedSb.length() > 0 ? connectedSb.toString() : "none");

            if (isConcMode) {
                int prevOwner = sConcurrentOwner;
                int nextOwner = prevOwner;
                if (sourceSideActive && !sinkSideActive) {
                    nextOwner = OWNER_SOURCE;
                } else if (sinkSideActive && !sourceSideActive) {
                    nextOwner = OWNER_SINK;
                } else if (!sourceSideActive && !sinkSideActive) {
                    nextOwner = OWNER_NONE;
                } else if (prevOwner == OWNER_NONE) {
                    // Simultaneous startup race: prefer already-connected source peer.
                    nextOwner = OWNER_SOURCE;
                }
                if (nextOwner != prevOwner) {
                    sConcurrentOwner = nextOwner;
                    if (nextOwner == OWNER_SOURCE) {
                        log("CONCURRENT policy: Source peer connected -> locking out Sink devices (headphones)");
                    } else if (nextOwner == OWNER_SINK) {
                        log("CONCURRENT policy: Sink device (headphone) connected -> locking out Source devices (phones)");
                    } else {
                        log("CONCURRENT policy: all devices disconnected -> unlocking both sides");
                    }
                }
            } else {
                sConcurrentOwner = OWNER_NONE;
            }

            String prevSourceOwner = sActiveSourceOwnerAddr;
            String ownerSourceAddr = null;
            if (isSinkMode || (isConcMode && sConcurrentOwner != OWNER_SINK)) {
                if (prevSourceOwner != null && connSourcePeers.contains(prevSourceOwner)) {
                    ownerSourceAddr = prevSourceOwner;
                } else if (!connSourcePeers.isEmpty()) {
                    for (Object dev : bonded) {
                        if (dev == null) continue;
                        String addr = getDevAddress(dev);
                        Integer roleObj = roles.get(addr);
                        if (roleObj != null && roleObj.intValue() == ROLE_SOURCE
                                && connSourcePeers.contains(addr)) {
                            ownerSourceAddr = addr;
                            break;
                        }
                    }
                    if (ownerSourceAddr == null) {
                        ownerSourceAddr = connSourcePeers.iterator().next();
                    }
                }
            }
            if ((ownerSourceAddr == null) ? (prevSourceOwner != null) : !ownerSourceAddr.equals(prevSourceOwner)) {
                sActiveSourceOwnerAddr = ownerSourceAddr;
                if (isSinkMode || isConcMode) {
                    if (ownerSourceAddr != null) {
                        log("Single-source policy (" + mode + "): locked to " + ownerSourceAddr + " -> blocking other Source devices");
                    } else if (prevSourceOwner != null) {
                        log("Single-source policy (" + mode + "): source disconnected -> unlocking Source devices");
                    }
                }
            }

            List<Object> cancelAutoDial = new ArrayList<Object>();
            for (Object dev : bonded) {
                if (dev == null) continue;
                String addr = getDevAddress(dev);
                int role = roles.containsKey(addr) ? roles.get(addr).intValue() : ROLE_OTHER;
                if (role == ROLE_OTHER) continue;

                boolean cancelThis = false;
                if (isSourceMode) {
                    if (role == ROLE_SOURCE) {
                        forbidDeviceProfile(ibt, sA2dpIface, PROFILE_A2DP, dev, addr);
                        forbidDeviceProfile(ibt, sHeadsetIface, PROFILE_HEADSET, dev, addr);
                        forbidDeviceProfile(ibt, sA2dpSinkIface, PROFILE_A2DP_SINK, dev, addr);
                    } else {
                        if (allowDeviceProfile(sA2dpIface, PROFILE_A2DP, dev, addr)) cancelThis = true;
                        if (allowDeviceProfile(sHeadsetIface, PROFILE_HEADSET, dev, addr)) cancelThis = true;
                    }
                } else if (isSinkMode) {
                    if (role == ROLE_SOURCE) {
                        forbidDeviceProfile(ibt, sA2dpIface, PROFILE_A2DP, dev, addr);
                        forbidDeviceProfile(ibt, sHeadsetIface, PROFILE_HEADSET, dev, addr);
                        if (ownerSourceAddr != null && !ownerSourceAddr.equals(addr)) {
                            forbidDeviceProfile(ibt, sA2dpSinkIface, PROFILE_A2DP_SINK, dev, addr);
                        } else {
                            if (allowDeviceProfile(sA2dpSinkIface, PROFILE_A2DP_SINK, dev, addr)) cancelThis = true;
                        }
                    } else {
                        forbidDeviceProfile(ibt, sA2dpIface, PROFILE_A2DP, dev, addr);
                        forbidDeviceProfile(ibt, sHeadsetIface, PROFILE_HEADSET, dev, addr);
                    }
                } else {
                    // CONCURRENT mutual exclusion + single-source policy:
                    // only one Source device at a time; multiple Sink headphones remain allowed.
                    if (role == ROLE_SOURCE) {
                        forbidDeviceProfile(ibt, sA2dpIface, PROFILE_A2DP, dev, addr);
                        forbidDeviceProfile(ibt, sHeadsetIface, PROFILE_HEADSET, dev, addr);
                        if (sConcurrentOwner == OWNER_SINK
                                || (ownerSourceAddr != null && !ownerSourceAddr.equals(addr))) {
                            forbidDeviceProfile(ibt, sA2dpSinkIface, PROFILE_A2DP_SINK, dev, addr);
                        } else {
                            if (allowDeviceProfile(sA2dpSinkIface, PROFILE_A2DP_SINK, dev, addr)) cancelThis = true;
                        }
                    } else {
                        if (sConcurrentOwner == OWNER_SOURCE) {
                            forbidDeviceProfile(ibt, sA2dpIface, PROFILE_A2DP, dev, addr);
                            forbidDeviceProfile(ibt, sHeadsetIface, PROFILE_HEADSET, dev, addr);
                        } else {
                            if (allowDeviceProfile(sA2dpIface, PROFILE_A2DP, dev, addr)) cancelThis = true;
                            if (allowDeviceProfile(sHeadsetIface, PROFILE_HEADSET, dev, addr)) cancelThis = true;
                        }
                    }
                }
                if (cancelThis) {
                    cancelAutoDial.add(dev);
                }
            }
            if (!cancelAutoDial.isEmpty()) {
                try { Thread.sleep(150); } catch (InterruptedException ignored) {}
                for (Object dev : cancelAutoDial) {
                    disconnectAllProfiles(ibt, dev);
                }
                try { Thread.sleep(150); } catch (InterruptedException ignored) {}
                for (Object dev : cancelAutoDial) {
                    if (getDevConnectionState(sHeadsetIface, dev) == 1
                            || getDevConnectionState(sA2dpIface, dev) == 1
                            || getDevConnectionState(sA2dpSinkIface, dev) == 1) {
                        disconnectAllProfiles(ibt, dev);
                    }
                }
            }
        } catch (Throwable t) {
            invalidateProxiesIfDead(t);
            log("enforceModeIsolation(" + mode + ") error: " + unwrap(t));
        }
    }

    private static void wakeGuardLoop() {
        synchronized (sGuardWakeLock) {
            sGuardWakeLock.notifyAll();
        }
    }

    private static void waitGuardLoop(long ms) {
        synchronized (sGuardWakeLock) {
            try {
                sGuardWakeLock.wait(ms);
            } catch (InterruptedException ignored) {
            }
        }
    }

    private static String normalizeConnState(String state) {
        if (state == null) return "";
        String s = state.trim().toUpperCase(Locale.US);
        if (s.startsWith("STATE_")) {
            s = s.substring(6);
        }
        return s;
    }

    private static void playConcurrentChime(boolean isConnect, String mac) {
        log((isConnect ? "connect" : "disconnect") + " chime (concurrent) for " + mac);
        try {
            Method m = sPlayChimeMethod;
            if (m == null) {
                m = A2dpSinkHelper.class.getDeclaredMethod("playChime", boolean.class);
                m.setAccessible(true);
                sPlayChimeMethod = m;
            }
            m.invoke(null, Boolean.valueOf(isConnect));
        } catch (Throwable t) {
            log("playConcurrentChime error: " + unwrap(t));
        }
    }

    private static void maybePlayConcurrentChime(String line) {
        if (!line.contains("A2dpSinkStateMachine") || !line.contains("Connection state changed:")) {
            return;
        }
        Matcher m = CONN_CHANGE_PATTERN.matcher(line);
        if (!m.find()) return;

        Matcher mm = LOG_MAC_PATTERN.matcher(line);
        final String mac = mm.find() ? mm.group(1).toUpperCase(Locale.US) : "UNKNOWN";
        String prev = normalizeConnState(m.group(1));
        String next = normalizeConnState(m.group(2));

        final boolean isConnect = "CONNECTED".equals(next)
                && ("DISCONNECTED".equals(prev) || "CONNECTING".equals(prev));
        boolean isDisconnect = "DISCONNECTED".equals(next)
                && ("CONNECTED".equals(prev) || "DISCONNECTING".equals(prev));
        if (!isConnect && !isDisconnect) return;

        long now = System.currentTimeMillis();
        String key = mac + ":" + isConnect;
        Long prevMs = sChimeDebounce.get(key);
        if (prevMs != null && (now - prevMs.longValue()) < 1000L) {
            return;
        }
        sChimeDebounce.put(key, Long.valueOf(now));
        sChimeExecutor.submit(new Runnable() {
            @Override
            public void run() {
                playConcurrentChime(isConnect, mac);
            }
        });
    }

    private static void startBtEventLogWatcher(final File sinkFlag, final File concurrentFlag, final File sourceFlag) {
        Thread t = new Thread(new Runnable() {
            @Override
            public void run() {
                while (true) {
                    Process p = null;
                    try {
                        long watcherStartMs = System.currentTimeMillis();
                        p = new ProcessBuilder(
                                "logcat", "-v", "brief", "-b", "main", "-T", "1",
                                "-s",
                                "A2dpSinkStateMachine:D",
                                "A2dpSinkStreamHandler:D",
                                "A2dpStateMachine:D",
                                "HeadsetStateMachine:D",
                                "A2dpService:D",
                                "HeadsetService:D",
                                "A2dpSinkService:D")
                                .redirectErrorStream(true).start();
                        BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
                        String line;
                        while ((line = br.readLine()) != null) {
                            String up = line.toUpperCase(Locale.US);
                            boolean isConnEvent = up.contains("CONNECTION STATE CHANGED")
                                    || up.contains("PROCESSCONNECTIONEVENT")
                                    || up.contains("->CONNECTED")
                                    || up.contains("->CONNECTING")
                                    || up.contains("->DISCONNECTED")
                                    || up.contains("->DISCONNECTING");
                            if (!isConnEvent) continue;

                            wakeGuardLoop();

                            boolean isSink = (sinkFlag != null && sinkFlag.exists());
                            boolean isConc = (concurrentFlag != null && concurrentFlag.exists());
                            boolean isSrc = (sourceFlag != null && sourceFlag.exists());
                            if (!isSrc && isConc && !isSink
                                    && (System.currentTimeMillis() - watcherStartMs) >= 350L) {
                                maybePlayConcurrentChime(line);
                            }
                            if (!isSrc && (isSink || isConc)
                                    && line.contains("A2dpSinkStateMachine")
                                    && up.contains("->DISCONNECTED")) {
                                try { Thread.sleep(250); } catch (InterruptedException ignored) {}
                                maybeResetStaleSinkFocus(true);
                                wakeGuardLoop();
                            }
                        }
                    } catch (Throwable err) {
                        log("bt event logcat watcher error: " + err);
                    } finally {
                        if (p != null) {
                            try { p.destroy(); } catch (Throwable ignored) {}
                        }
                    }
                    try { Thread.sleep(2000); } catch (InterruptedException ignored) {}
                }
            }
        }, "bt-event-watcher");
        t.setDaemon(true);
        t.start();
    }

    private static String detectFlagMode(File sinkFlag, File concFlag, File srcFlag) {
        if (srcFlag != null && srcFlag.exists()) return "source";
        if (concFlag != null && concFlag.exists()) return "concurrent";
        if (sinkFlag != null && sinkFlag.exists()) return "sink";
        return "";
    }

    private static void runGuardLoop(File sinkFlag, File searchableFlag, File concurrentFlag, File sourceFlag) {
        log("guards active (sink=" + (sinkFlag != null && sinkFlag.exists())
                + ", concurrent=" + (concurrentFlag != null && concurrentFlag.exists())
                + ", source=" + (sourceFlag != null && sourceFlag.exists())
                + ", searchable=" + (searchableFlag != null && searchableFlag.exists()) + ")");
        startBtEventLogWatcher(sinkFlag, concurrentFlag, sourceFlag);

        boolean wasConcurrentSearchable = false;
        boolean didStartupScanModeReset = false;
        boolean didStartupFocusCheck = false;
        long lastFocusPollMs = 0L;

        while (true) {
            boolean isConc = concurrentFlag != null && concurrentFlag.exists();
            try {
                boolean isSink = sinkFlag != null && sinkFlag.exists();
                boolean isSrc = sourceFlag != null && sourceFlag.exists();
                boolean isSearch = searchableFlag != null && searchableFlag.exists();
                String mode = isSrc ? "source" : (isConc ? "concurrent" : (isSink ? "sink" : ""));
                long now = System.currentTimeMillis();

                Object adapter = getAdapter();
                boolean btOn = isBtEnabled(adapter);

                if (btOn) {
                    if (isConc) {
                        int sm = getScanMode();
                        if (isSearch) {
                            if (sm != 23) {
                                boolean ok = setScanMode(23);
                                log("concurrent always-searchable scanmode=23 (was " + sm + ", ok=" + ok + ")");
                            }
                            wasConcurrentSearchable = true;
                        } else if (wasConcurrentSearchable || !didStartupScanModeReset) {
                            if (sm == 23) {
                                boolean ok = setScanMode(21);
                                log("concurrent always-searchable off -> scanmode=21 (ok=" + ok + ")");
                            }
                            wasConcurrentSearchable = false;
                            didStartupScanModeReset = true;
                        }
                    } else if (isSrc) {
                        if (!didStartupScanModeReset) {
                            int sm = getScanMode();
                            if (sm == 23) {
                                boolean ok = setScanMode(21);
                                log("source mode startup -> scanmode=21 (ok=" + ok + ")");
                            }
                            didStartupScanModeReset = true;
                        }
                    } else {
                        didStartupScanModeReset = false;
                        wasConcurrentSearchable = false;
                    }

                    if (!mode.isEmpty()) {
                        enforceModeIsolation(mode);
                    }

                    if (isSink || isConc) {
                        if (!didStartupFocusCheck) {
                            didStartupFocusCheck = true;
                            maybeResetStaleSinkFocus(false);
                        } else if ((now - lastFocusPollMs) >= 4000L) {
                            lastFocusPollMs = now;
                            maybeResetStaleSinkFocus(false);
                        }
                    } else {
                        didStartupFocusCheck = false;
                    }
                } else {
                    didStartupScanModeReset = false;
                    didStartupFocusCheck = false;
                    sConcurrentOwner = OWNER_NONE;
                    sActiveSourceOwnerAddr = null;
                    writeConnectedSummary("none");
                }
            } catch (Throwable t) {
                log("guard loop error: " + t);
            }
            waitGuardLoop(isConc ? 500L : 1500L);
        }
    }

    public static void main(String[] args) throws Exception {
        if (args == null || args.length == 0) {
            A2dpSinkHelper.main(new String[0]);
            return;
        }
        String cmd = args[0];
        if ("focus-reset".equals(cmd)) {
            maybeResetStaleSinkFocus(true);
            System.exit(0);
            return;
        }
        if ("enforce-source".equals(cmd)) {
            enforceModeIsolation("source");
            System.exit(0);
            return;
        }
        if ("enforce-policy".equals(cmd)) {
            String m = (args.length > 1) ? args[1] : detectFlagMode(
                    new File("/data/local/tmp/a2dp_sink_yunluo.sink"),
                    new File("/data/local/tmp/a2dp_sink_yunluo.concurrent"),
                    new File("/data/local/tmp/a2dp_sink_yunluo.source"));
            enforceModeIsolation(m);
            System.exit(0);
            return;
        }
        if (!"daemon".equals(cmd)) {
            A2dpSinkHelper.main(args);
            return;
        }

        final File sinkFlag = args.length > 1 ? new File(args[1]) : new File("/data/local/tmp/a2dp_sink_yunluo.sink");
        final File searchFlag = args.length > 2 ? new File(args[2]) : new File("/data/local/tmp/a2dp_sink_yunluo.autopair");
        final File concFlag = args.length > 3 ? new File(args[3]) : new File("/data/local/tmp/a2dp_sink_yunluo.concurrent");
        final File srcFlag = args.length > 4 ? new File(args[4]) : new File("/data/local/tmp/a2dp_sink_yunluo.source");

        ensureMainLooperAndContext();

        if (sinkFlag.exists()) {
            Thread guardThread = new Thread(new Runnable() {
                @Override
                public void run() {
                    runGuardLoop(sinkFlag, searchFlag, concFlag, srcFlag);
                }
            }, "helper-guards");
            guardThread.setDaemon(true);
            guardThread.start();
            A2dpSinkHelper.main(new String[]{"daemon", sinkFlag.getPath(), searchFlag.getPath()});
        } else {
            runGuardLoop(sinkFlag, searchFlag, concFlag, srcFlag);
        }
    }
}
