using System.Text;
using System.Windows;
using OpenListWindows.Services;

namespace OpenListWindows;

public partial class App : Application
{
    public static AppPaths Paths { get; private set; } = null!;
    public static OpenListBackendService Backend { get; private set; } = null!;
    public static CloudSyncService CloudSync { get; private set; } = null!;
    public static SubtitleNormalizerService Subtitles { get; private set; } = null!;
    public static MpvPlayerService Player { get; private set; } = null!;
    public static LanCastService Cast { get; private set; } = null!;
    public static QuarkQrLoginService QuarkQr { get; private set; } = null!;
    public static OneOneFiveQrLoginService OneOneFiveQr { get; private set; } = null!;
    public static LocalApiBridgeServer BridgeServer { get; private set; } = null!;

    protected override void OnStartup(StartupEventArgs e)
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        base.OnStartup(e);

        Paths = new AppPaths();
        Paths.EnsureDirectories();

        Backend = new OpenListBackendService(Paths);
        var backendStartTask = Task.Run(() => Backend.EnsureRunningAsync());
        CloudSync = new CloudSyncService(Paths, Backend);
        Subtitles = new SubtitleNormalizerService(Paths, Backend);
        Player = new MpvPlayerService(Paths, Backend, Subtitles, CloudSync);
        Cast = new LanCastService(Backend, Subtitles, CloudSync, Player);
        QuarkQr = new QuarkQrLoginService(Backend, CloudSync);
        OneOneFiveQr = new OneOneFiveQrLoginService(Backend, CloudSync);
        BridgeServer = new LocalApiBridgeServer(Paths, Backend, CloudSync, Subtitles, Player, Cast, QuarkQr, OneOneFiveQr);

        BridgeServer.Start();
        _ = Task.Run(async () =>
        {
            await backendStartTask;
            await CloudSync.SyncIfSignedInAsync();
        });
    }

    protected override void OnExit(ExitEventArgs e)
    {
        try { OneOneFiveQr?.StopSession(); } catch { }
        try { Cast?.StopCasting(); } catch { }
        try { BridgeServer?.Stop(); } catch { }
        try { Backend?.StopManagedBackend(); } catch { }
        base.OnExit(e);
    }
}
