import Foundation

/// One field's words, in the three languages the yamabiko panel speaks.
struct FieldText {
    let en: String
    let zh: String
    let ja: String

    func text(for language: PanelLang) -> String {
        switch language {
        case .en: return en
        case .zh: return zh
        case .zhHant: return PanelStrings.traditional(zh)
        case .ja: return ja
        }
    }
}

/// Labels and help for the configuration form, taken from yamabiko's panel
/// (gui/lib/settingspage.dart) and its Chinese and Japanese tables.
enum FieldCatalog {
    static let info: [String: (label: FieldText, help: FieldText)] = [
        "autotune": (
            label: FieldText(en: "Choose the obfuscation's prefix again every", zh: "每隔这么久重新选一次混淆的前缀", ja: "難読化の先頭の形を選び直す間隔"),
            help: FieldText(en: "Both are tried on the path as it is and the better is kept, again this often. Needs obfuscation. Empty: never.", zh: "在当前线路上把两种都试一遍，留下好的那个，并按这个间隔重做。需要开混淆。留空：不做。", ja: "今の経路で二つとも試し、良いほうを残します。この間隔で繰り返します。難読化が必要です。空欄: 行わない。")
        ),
        "calibrate": (
            label: FieldText(en: "Keep measuring", zh: "持续测量", ja: "測定を続ける"),
            help: FieldText(en: "The sizes dropped are found at the start and followed as they change.", zh: "启动时测出被丢弃的长度，之后随变化跟踪。", ja: "破棄されるサイズを起動時に調べ、変化に追従します。")
        ),
        "cc_enabled": (
            label: FieldText(en: "Pace at the path's rate", zh: "按线路速率发送", ja: "経路のレートでペーシングする"),
            help: FieldText(en: "What the adapter carries goes at the rate the path was measured to deliver, not as fast as it comes.", zh: "网卡承载的流量按测得的线路速率发出，而不是来多快发多快。", ja: "アダプターが運ぶものは、来た速さのままではなく、経路が届けられると測ったレートで送られます。")
        ),
        "conn_window": (
            label: FieldText(en: "Connection window", zh: "连接窗口", ja: "接続ウィンドウ"),
            help: FieldText(en: "How far the server may send ahead of what applications have read, all streams together, as 32M (K, M, G): the most yamabiko holds for them. One download has a quarter of it; more lets one go faster over a long, fast path. Empty: 32M, or less where yamabiko is told to keep within a memory limit.", zh: "服务器最多可以比应用已读的部分超前多少（所有流合计，写成 32M 这样，单位 K、M、G），也就是 yamabiko 最多替应用暂存多少。单个下载最多占其中四分之一；调大能让单个下载在远距离高速线路上更快。留空为 32M；设了内存上限时取更小的值。", ja: "アプリが読み終えた分より、サーバーがどこまで先に送ってよいか（全ストリーム合計、32M のように K・M・G で）。yamabiko が預かる量の上限です。1 本のダウンロードはその 4 分の 1 まで。大きくすると遠くて速い経路で 1 本のダウンロードが速くなります。空欄なら 32M、メモリの上限が指定されていればそれより小さくなります。")
        ),
        "control": (
            label: FieldText(en: "Control address", zh: "控制地址", ja: "制御アドレス"),
            help: FieldText(en: "Where yamabiko answers this panel and other tools: unix:yamabiko.sock, a file beside this configuration that only who may change the configuration can use, or 127.0.0.1:PORT. The panel reads it from the configuration when it starts; now it asks at {address}.", zh: "yamabiko 在这里应答面板和其他工具：unix:yamabiko.sock（配置文件旁边的一个文件，只有能改配置的人能用），或 127.0.0.1:端口。面板启动时从配置里读取它，现在连的是 {address}。", ja: "yamabiko がこのパネルやほかのツールに応答する場所です。unix:yamabiko.sock（この設定ファイルの隣に置かれるファイルで、設定を変更できる人だけが使えます）か、127.0.0.1:ポート番号を指定します。パネルは起動時に設定からこれを読み取ります。現在の問い合わせ先は {address} です。")
        ),
        "domestic": (
            label: FieldText(en: "Home country", zh: "所在国家", ja: "本拠の国"),
            help: FieldText(en: "The networks registered to it are kept off the tunnel, and names are sorted as for a client there.", zh: "登记在该国的网段不走隧道，域名按该国客户端的视角分流。", ja: "その国に登録されたネットワークはトンネルを通さず、名前はその国のクライアントとして振り分けます。")
        ),
        "fec_enabled": (
            label: FieldText(en: "Send repair packets", zh: "发送修复包", ja: "修復パケットを送る"),
            help: FieldText(en: "As many as the loss measured calls for.", zh: "数量按测得的丢包率决定。", ja: "測定した損失に応じた数を送ります。")
        ),
        "fec_gen": (
            label: FieldText(en: "Packets to a group", zh: "每组的包数", ja: "1 グループのパケット数"),
            help: FieldText(en: "Repairs are made over groups of this many.", zh: "修复包按这么多个包为一组生成。", ja: "修復パケットはこの数ごとのグループに対して作られます。")
        ),
        "fec_harq": (
            label: FieldText(en: "Ask again for what repair could not rebuild", zh: "修复不了的再向对端要", ja: "修復できなかった分を再要求する"),
            help: FieldText(en: "The other end sends fresh repairs for a group that is still short.", zh: "对端会为仍然缺包的组补发新的修复包。", ja: "まだ足りないグループに対して、相手側が新しい修復パケットを送ります。")
        ),
        "fec_min": (
            label: FieldText(en: "Repairs to a group at least", zh: "每组至少的修复包数", ja: "1 グループあたりの最小修復数"),
            help: FieldText(en: "Sent even while nothing is lost. 0 leaves a clean path without them.", zh: "没有丢包时也发送。填 0 则干净的线路上不发。", ja: "損失がなくても送ります。0 なら、損失のない経路では送りません。")
        ),
        "fec_target": (
            label: FieldText(en: "fec_target", zh: "fec_target", ja: "fec_target"),
            help: FieldText(en: "", zh: "", ja: "")
        ),
        "gateway_enabled": (
            label: FieldText(en: "Carry the devices that route through this machine", zh: "承载经本机转发的设备", ja: "このマシンを経由する機器を運ぶ"),
            help: FieldText(en: "Set the device's gateway and DNS server to this machine's address, by hand or in the router.", zh: "把设备的网关和 DNS 服务器设成本机地址，手动设置或在路由器里设置。", ja: "機器のゲートウェイと DNS サーバーを、手動またはルーターでこのマシンのアドレスに設定します。")
        ),
        "hop": (
            label: FieldText(en: "A new session about every", zh: "每隔大约这么久换一个新会话", ja: "新しいセッションに切り替える間隔 (おおよそ)"),
            help: FieldText(en: "From fresh source ports, with a handshake of its own; connections go on across it. Empty: never.", zh: "换新的源端口、重新握手；已有连接不受影响。留空：不换。", ja: "新しい送信元ポートと独自のハンドシェイクで作り直します。接続はそのまま続きます。空欄: 切り替えない。")
        ),
        "keepalive": (
            label: FieldText(en: "Keepalive every", zh: "保活间隔", ja: "キープアライブの間隔"),
            help: FieldText(en: "What an idle session sends so that the path keeps it.", zh: "空闲会话为了不被线路丢弃而发送的包。", ja: "アイドル中のセッションを経路に保持させるために送ります。")
        ),
        "look": (
            label: FieldText(en: "Look", zh: "外形", ja: "外形"),
            help: FieldText(en: "A session opens as a browser's handshake to a site, in the obfuscation's place: QUIC over UDP, TLS over TCP.", zh: "会话开头做成浏览器访问某个站点的握手，代替混淆：UDP 上用 QUIC，TCP 上用 TLS。", ja: "セッションの開始を、ブラウザーがサイトに接続するハンドシェイクの形にします。難読化の代わりに使い、UDP では QUIC、TCP では TLS です。")
        ),
        "look_name": (
            label: FieldText(en: "The site the look asks for", zh: "外形请求的站点", ja: "外形が要求するサイト"),
            help: FieldText(en: "The name the server was given for its look.", zh: "服务器配置外形时用的站点名。", ja: "サーバー側で外形に設定したサイト名。")
        ),
        "max_rate": (
            label: FieldText(en: "Upload at most", zh: "上传上限", ja: "アップロードの上限"),
            help: FieldText(en: "Your line's upload speed in bits a second, as 30M (k, M, G): what yamabiko sends as streams never goes faster. Empty: found as it goes.", zh: "线路的上行速度（比特每秒，写成 30M 这样，单位 k、M、G）。yamabiko 以流发送的速度不会超过它。留空则自动测定。", ja: "回線の上り速度（ビット毎秒、30M のように k・M・G で）。yamabiko がストリームで送る速さはこれを超えません。空欄なら自動で見つけます。")
        ),
        "metrics": (
            label: FieldText(en: "Metrics address", zh: "指标地址", ja: "メトリクスのアドレス"),
            help: FieldText(en: "Figures for Prometheus at /metrics. Empty: none.", zh: "在 /metrics 提供给 Prometheus 的指标。留空：不提供。", ja: "Prometheus 用の数値を /metrics で提供します。空欄: 提供しない。")
        ),
        "mtu": (
            label: FieldText(en: "Largest datagram", zh: "最大数据报", ja: "最大データグラム"),
            help: FieldText(en: "What may go on the wire at most.", zh: "线路上允许发送的最大长度。", ja: "回線に送れる最大サイズ。")
        ),
        "names_auto": (
            label: FieldText(en: "Sort names no rule names", zh: "没有规则的域名也分流", ja: "規則にない名前も振り分ける"),
            help: FieldText(en: "A probe through the tunnel asks what a client on a domestic network would be told, and the name goes direct where the answer is domestic.", zh: "经隧道发一次探测，询问境内网络上的客户端会得到什么回答；回答是境内地址的域名就直连。", ja: "トンネル経由のプローブで、国内ネットワークのクライアントならどう答えられるかを尋ね、答えが国内なら直結にします。")
        ),
        "names_enabled": (
            label: FieldText(en: "Sort names", zh: "按域名分流", ja: "ドメイン名で振り分ける"),
            help: FieldText(en: "Off, names are not looked at: addresses alone decide what goes where.", zh: "关闭后不看域名，只按地址决定走向。", ja: "オフにするとドメイン名は見ず、アドレスだけで行き先を決めます。")
        ),
        "names_remember": (
            label: FieldText(en: "Keep what probes found", zh: "保留探测结果", ja: "プローブの結果を保存"),
            help: FieldText(en: "Across restarts, encrypted for this user alone. Turned off, what was kept is deleted.", zh: "跨重启保留，只为当前用户加密保存。关闭后，已保留的会被删除。", ja: "再起動後も保持し、このユーザー専用に暗号化します。オフにすると、保存済みのものは削除されます。")
        ),
        "names_serve_stale": (
            label: FieldText(en: "Answers kept past their time", zh: "过期回答继续使用的时间", ja: "期限切れの応答を使い続ける時間"),
            help: FieldText(en: "An answer through the tunnel is given again this long after it ran out, while a new one is fetched. 0 keeps none.", zh: "经隧道得到的回答过期后，在这段时间内仍会继续给出，同时去取新的。填 0 则不保留。", ja: "トンネル経由の応答は、期限が切れてもこの時間だけ再利用し、その間に新しい応答を取得します。0 なら保持しません。")
        ),
        "names_subnet": (
            label: FieldText(en: "The network a probe asks for", zh: "探测时声称的网段", ja: "プローブで名乗るネットワーク"),
            help: FieldText(en: "A domestic network, /16 to /24: the probe asks what a client there would be told.", zh: "一个境内网段，/16 到 /24：探测询问那里的客户端会得到什么回答。", ja: "国内のネットワーク (/16〜/24)。プローブは、そこのクライアントならどう答えられるかを尋ねます。")
        ),
        "obfs_enabled": (
            label: FieldText(en: "Obfuscation", zh: "混淆", ja: "難読化"),
            help: FieldText(en: "Every datagram keyed by the password, with no fixed bytes. Set on both ends; a public server needs it or a look.", zh: "每个数据报都用密码加密变形，没有固定字节。两端都要开；公网服务器需要开它或使用外形。", ja: "すべてのデータグラムをパスワードで変形し、固定のバイト列を残しません。両端で設定します。公開サーバーにはこれか外形が必要です。")
        ),
        "obfs_prefix": (
            label: FieldText(en: "Each datagram begins", zh: "每个数据报的开头", ja: "各データグラムの先頭"),
            help: FieldText(en: "As a TLS record does, or with nothing fixed.", zh: "像 TLS 记录那样，或者没有固定内容。", ja: "TLS レコードのようにするか、固定の内容を置きません。")
        ),
        "paths": (
            label: FieldText(en: "Paths", zh: "路径数", ja: "経路数"),
            help: FieldText(en: "Sockets to the server, each with its own source port. Routers send different ports over different links, which lose differently: the ones that lose least are used. UDP only.", zh: "连到服务器的套接字数，每个用不同的源端口。路由器会把不同端口送上不同的链路，丢包情况各不相同：用丢得最少的那些。仅 UDP。", ja: "サーバーへのソケット数で、それぞれ別の送信元ポートを使います。ルーターはポートごとに別のリンクへ送り、損失も異なるため、損失の少ないものを使います。UDP のみ。")
        ),
        "pmtu": (
            label: FieldText(en: "Find the largest size that passes whole", zh: "找出不分片能通过的最大长度", ja: "分割されずに通る最大サイズを探す"),
            help: FieldText(en: "So that nothing is fragmented on the way.", zh: "这样途中不会被分片。", ja: "途中で断片化されないようにします。")
        ),
        "policy": (
            label: FieldText(en: "A datagram of a dropped size", zh: "遇到会被丢弃的长度时", ja: "破棄されるサイズのデータグラム"),
            help: FieldText(en: "Padded past the sizes, or split under them.", zh: "填充到比它长，或者拆分到比它短。", ja: "それより大きくなるまで詰めるか、小さく分割します。")
        ),
        "reorder": (
            label: FieldText(en: "Put packets back in order", zh: "把包重新排好顺序", ja: "パケットの順序を戻す"),
            help: FieldText(en: "A path that reorders makes the TCP inside resend for nothing. Packets in order are not held.", zh: "乱序的线路会让隧道内的 TCP 白白重传。本来就按序的包不会被扣留。", ja: "順序が入れ替わる経路では、内側の TCP が無駄に再送します。順序どおりのパケットは保留しません。")
        ),
        "reorder_depth": (
            label: FieldText(en: "Packets held behind a missing one", zh: "缺包后面最多压多少个包", ja: "欠けたパケットの後ろに溜める数"),
            help: FieldText(en: "One further ahead than this ends the wait at once. Empty: 256.", zh: "比这更靠后的包一到，就立刻不再等。留空为 256。", ja: "これより先のパケットが届くと、待つのをすぐにやめます。空欄なら 256。")
        ),
        "reorder_hold": (
            label: FieldText(en: "Wait for a missing packet", zh: "等缺的包多久", ja: "欠けたパケットを待つ時間"),
            help: FieldText(en: "Before it is given up and what is held behind it passes: long enough for its repair to come. Empty: 40 ms.", zh: "超过这个时间就放弃它，把后面压着的包放行：要长到它的修复包来得及到。留空为 40 ms。", ja: "あきらめて後ろに溜めたパケットを通すまでの時間。修復パケットが届くだけの長さにします。空欄なら 40 ms。")
        ),
        "report": (
            label: FieldText(en: "Write the path's figures to the log every", zh: "每隔这么久把线路数据写进日志", ja: "経路の数値をログに書く間隔"),
            help: FieldText(en: "Loss, delay and what repair did, as a summary. Empty: never.", zh: "丢包、延迟和修复效果的汇总。留空：不写。", ja: "損失、遅延、修復の結果をまとめて書きます。空欄: 書かない。")
        ),
        "route_ipv6": (
            label: FieldText(en: "IPv6", zh: "IPv6", ja: "IPv6"),
            help: FieldText(en: "Refused, applications fall back to IPv4 and nothing goes round the tunnel; left alone, IPv6 goes out as it would without yamabiko. Through the tunnel, the adapter needs an IPv6 address after its IPv4 one, in the network the server gives its clients, and what goes direct goes by IPv4.", zh: "拒绝时，应用会退回 IPv4，不会有流量绕过隧道；放行时，IPv6 照没有 yamabiko 时那样直接出去。走隧道时，网卡地址里要在 IPv4 地址后面写上 IPv6 地址（在服务端分给客户端的网段里），直连的流量只走 IPv4。", ja: "拒否すると、アプリは IPv4 に切り替わり、トンネルを迂回する通信はなくなります。任せると、IPv6 は yamabiko がないときと同じように出ていきます。トンネル経由にする場合は、アダプターの IPv4 アドレスの後ろに IPv6 アドレス（サーバーがクライアントに割り当てるネットワークのもの）を書きます。直結するものは IPv4 で通ります。")
        ),
        "route_refresh": (
            label: FieldText(en: "Lists at an address are fetched again after", zh: "按地址指定的名单多久重新下载", ja: "アドレスで指定したリストを取り直す間隔"),
            help: FieldText(en: "A rule may name a list by its https address. A copy is kept, and fetched again once it is this old. 0 fetches a list once and keeps it.", zh: "规则里的名单可以写 https 地址。程序保留一份副本，副本超过这个时间就重新下载。填 0 则只下载一次，之后一直用它。", ja: "ルールではリストを https のアドレスで指定できます。控えを保存し、この時間が過ぎると取り直します。0 なら一度だけ取得してそのまま使います。")
        ),
        "socks_listen": (
            label: FieldText(en: "Listens at", zh: "监听地址", ja: "待ち受けアドレス"),
            help: FieldText(en: "127.0.0.1 serves this machine alone. 0.0.0.0 serves the devices on its private networks too: the Devices page gives each a key.", zh: "127.0.0.1 只供本机使用。0.0.0.0 还供本机所在私有网络上的设备使用：在“设备”页给每台设备发密钥。", ja: "127.0.0.1 はこのマシン専用です。0.0.0.0 にすると、同じプライベートネットワークの機器も使えます。「デバイス」ページで機器ごとにキーを発行します。")
        ),
        "streams_tcp": (
            label: FieldText(en: "TCP as streams", zh: "TCP 走流", ja: "TCP をストリームで送る"),
            help: FieldText(en: "A TCP connection ends here and the exit opens its own, the long way carried by the stream layer. Off, it goes as packets through the tunnel.", zh: "TCP 连接在本机终结，由出口另开一条，中间的长途由流层承载。关闭后按包走隧道。", ja: "TCP 接続はここで終端し、出口が別の接続を開きます。長い区間はストリーム層が運びます。オフにすると、パケットのままトンネルを通ります。")
        ),
        "streams_udp": (
            label: FieldText(en: "UDP as datagrams on streams", zh: "UDP 走流上的数据报", ja: "UDP をストリーム上のデータグラムで送る"),
            help: FieldText(en: "Sent once, where the tunnel's repair would recover a lost packet: off unless the exit needs it.", zh: "只发一次，丢了不会像隧道那样修复：除非出口需要，否则关闭。", ja: "送信は 1 回だけで、トンネルのように失われたパケットを修復しません。出口が必要としない限りオフにします。")
        ),
        "tcp_insecure": (
            label: FieldText(en: "Accept any certificate", zh: "接受任何证书", ja: "どの証明書も受け入れる"),
            help: FieldText(en: "For a server with a certificate it signed itself.", zh: "用于使用自签名证书的服务器。", ja: "自己署名証明書のサーバー用です。")
        ),
        "tcp_sni": (
            label: FieldText(en: "TLS server name", zh: "TLS 服务器名", ja: "TLS サーバー名"),
            help: FieldText(en: "Named, the TCP stream is wrapped in TLS that asks for it. Empty, plain TCP.", zh: "填写后，TCP 流外面包一层请求该名称的 TLS。留空则为普通 TCP。", ja: "指定すると、TCP ストリームをその名前を要求する TLS で包みます。空欄なら素の TCP です。")
        ),
        "transport": (
            label: FieldText(en: "Transport", zh: "传输", ja: "トランスポート"),
            help: FieldText(en: "UDP unless the path does not pass it.", zh: "除非线路不放行 UDP，否则用 UDP。", ja: "経路が UDP を通さない場合を除き、UDP を使います。")
        ),
        "tun": (
            label: FieldText(en: "Name", zh: "名称", ja: "名前"),
            help: FieldText(en: "What the system calls the adapter.", zh: "系统里这块网卡的名字。", ja: "システム上でのアダプター名。")
        ),
        "tun_addr": (
            label: FieldText(en: "Address", zh: "地址", ja: "アドレス"),
            help: FieldText(en: "This machine's address inside the tunnel, with its network. Each client of an exit has its own. With IPv6 through the tunnel, its IPv6 address follows after a comma: 10.9.0.2/24,fd09::2/64.", zh: "这台机器在隧道内的地址和网段。同一个出口的每个客户端各用各的。IPv6 走隧道时，在逗号后面写 IPv6 地址：10.9.0.2/24,fd09::2/64。", ja: "トンネル内でのこのマシンのアドレスとネットワーク。同じ出口のクライアントはそれぞれ別のものを使います。IPv6 をトンネル経由にする場合は、カンマの後ろに IPv6 アドレスを書きます：10.9.0.2/24,fd09::2/64。")
        ),
        "tun_mtu": (
            label: FieldText(en: "Largest packet", zh: "最大包长", ja: "最大パケット"),
            help: FieldText(en: "The adapter's MTU: what an application's packet may measure before the tunnel wraps it.", zh: "网卡的 MTU：应用的包在被隧道封装之前最大能有多长。", ja: "アダプターの MTU。トンネルが包む前の、アプリのパケットの最大サイズです。")
        ),
        "verbose": (
            label: FieldText(en: "Say more in the log", zh: "日志写得更详细", ja: "ログを詳しくする"),
            help: FieldText(en: "Every decision, for finding a fault.", zh: "记录每一个决定，用于排查问题。", ja: "不具合の調査用に、すべての判断を記録します。")
        ),
    ]
}
