import Foundation

enum CoachLanguage: String, CaseIterable, Identifiable, Codable {
    case en, zh

    var id: String { rawValue }
    var speechCode: String { self == .en ? "en-US" : "zh-CN" }
    var displayName: String { self == .en ? "English" : "中文" }
}

/// Something the coach can say. The words come from `text(_:)`.
enum Phrase: Equatable {
    case coachOn, coachOff
    /// Detection turned itself off after a while with no swing.
    case autoOff
    case ready
    case framing(FramingIssue)
    case angle(CameraAngle)
    case goodSwing
    /// Detection started in a drill mode.
    case drillOn(TrainingMode)
    /// A drill rep with nothing to fix.
    case drillGood
    /// Said after the faults: the other checks on this swing passed.
    case restGood
    case fault(Finding, Handedness)
    case checkPassed(CheckID, Handedness)
    case checkSkipped(CheckID, Handedness)
    case tempo(Double)
    case drill(CheckID, Handedness)
    /// Hand speed from the Apple Watch (m/s), and how it compares with the
    /// recent average (m/s, nil when there is no average yet or it is the same).
    case handSpeed(Double, change: Double?)

    /// Praise for the swing: gets the good-swing chime.
    var isPraise: Bool {
        switch self {
        case .goodSwing, .drillGood, .checkPassed: return true
        default: return false
        }
    }

    func text(_ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        switch self {
        case .coachOn:
            return zh ? "开始检测，准备好就站位。" : "Detection on. Set up when you're ready."
        case .coachOff:
            return zh ? "检测已关闭。" : "Detection off."
        case .autoOff:
            return zh ? "五分钟没有挥杆，检测已关闭。按一下耳机或开始按钮重新开始。"
                : "No swing for five minutes, so detection is off. Press your AirPods or Start to begin again."
        case .ready:
            return zh ? "好。" : "Ready."
        case .framing(let issue):
            return Phrases.framing(issue, lang)
        case .angle(let angle):
            switch angle {
            case .downTheLine: return zh ? "身后视角。" : "Down the line view."
            case .faceOn: return zh ? "正面视角。" : "Face on view."
            case .unknown: return zh ? "看不出拍摄角度，请从身后或正面拍。" : "Camera angle unclear. Film from behind or face on."
            }
        case .goodSwing:
            return zh ? "这杆不错。" : "Good swing."
        case .drillOn(let mode):
            return zh ? "\(mode.name(lang))训练，准备好就站位。" : "\(mode.name(lang)) drill. Set up when you're ready."
        case .drillGood:
            return zh ? "很好，两边都到L，肩膀带着手转。" : "Good. L to L, with the shoulders turning the hands."
        case .restGood:
            return zh ? "其他都到位。" : "Everything else was good."
        case .fault(let finding, let h):
            return Phrases.fault(finding, h, lang)
        case .checkPassed(let check, let h):
            return zh ? "\(Phrases.checkName(check, h, lang))：很好。" : "\(Phrases.checkName(check, h, lang)): good."
        case .checkSkipped(let check, let h):
            return zh ? "这杆没法检查\(Phrases.checkName(check, h, lang))。"
                : "Couldn't check \(Phrases.checkName(check, h, lang).lowercased()) on that swing."
        case .tempo(let ratio):
            let r = String(format: "%.1f", ratio)
            return zh ? "节奏\(r)比1。" : "Tempo \(r) to 1."
        case .drill(let check, let h):
            return Phrases.drill(check, h, lang)
        case .handSpeed(let speed, let change):
            return Phrases.handSpeed(speed, change: change, lang)
        }
    }
}

/// All the words, in English and Chinese. The Chinese follows the wording of
/// docs/swing-checklist.md.
enum Phrases {
    private static func trail(_ h: Handedness, _ lang: CoachLanguage) -> String {
        lang == .zh ? (h == .right ? "右" : "左") : (h == .right ? "right" : "left")
    }

    private static func lead(_ h: Handedness, _ lang: CoachLanguage) -> String {
        lang == .zh ? (h == .right ? "左" : "右") : (h == .right ? "left" : "right")
    }

    static func checkName(_ check: CheckID, _ h: Handedness, _ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        switch check {
        case .drillTurnBack: return zh ? "上杆转肩" : "Shoulder turn going back"
        case .drillLBack: return zh ? "上杆到L" : "L going back"
        case .drillTurnThrough: return zh ? "送杆转肩" : "Shoulder turn going through"
        case .drillLThrough: return zh ? "送杆到L" : "L going through"
        case .drillSteadyBase: return zh ? "下盘稳定" : "Quiet lower body"
        case .clubheadP2: return zh ? "P2 杆头位置" : "Club head at P2"
        case .postureAtImpact: return zh ? "击球时前倾" : "Posture at impact"
        case .postureAfterImpact: return zh ? "送杆前倾保持" : "Posture after impact"
        case .handsAboveHead: return zh ? "顶点手的高度" : "Hand height at the top"
        case .hipLine: return zh ? "臀线" : "Hip line"
        case .topOverAnkle: return zh ? "顶点手对齐\(trail(h, lang))脚踝" : "Hands over \(trail(h, lang)) ankle at the top"
        case .leadArmPlane: return zh ? "顶点\(lead(h, lang))臂平行杆身线" : "\(lead(h, lang).capitalized) arm parallel to the shaft line"
        case .clubAboveHead: return zh ? "顶点杆头不低于手" : "Club head no lower than the hands at the top"
        case .trailForearm: return zh ? "顶点\(trail(h, lang))前臂垂直" : "\(trail(h, lang).capitalized) forearm vertical at the top"
        case .hipSway: return zh ? "臀部晃动" : "Hip sway"
        case .hangingBack: return zh ? "重心转移" : "Weight shift"
        case .headSway: return zh ? "头的左右移动" : "Head movement"
        case .headHeight: return zh ? "头的高度" : "Head height"
        case .leadArmBent: return zh ? "顶点\(lead(h, lang))臂" : "\(lead(h, lang).capitalized) arm at the top"
        case .trailElbow: return zh ? "\(trail(h, lang))手肘位置" : "\(trail(h, lang).capitalized) elbow"
        case .flyingElbow: return zh ? "顶点\(trail(h, lang))肘朝下" : "\(trail(h, lang).capitalized) elbow down at the top"
        case .leadArmShoulders: return zh ? "顶点\(lead(h, lang))臂和肩膀一条线" : "\(lead(h, lang).capitalized) arm on the shoulder line"
        case .trailElbowDown: return zh ? "顶点\(trail(h, lang))肘指向地面" : "\(trail(h, lang).capitalized) elbow pointing at the ground"
        case .gripKnee: return zh ? "下杆手和\(trail(h, lang))膝的空间" : "Room for the hands coming down"
        case .armTriangle: return zh ? "顶点手臂三角" : "Arm triangle at the top"
        case .shaftBackswing: return zh ? "上杆杆身指向" : "Shaft going back"
        case .shaftDownswing: return zh ? "下杆杆身变浅" : "Shaft shallowing"
        case .handsOnPlane: return zh ? "下杆沿平面线" : "Down on the plane line"
        case .shaftFollowThrough: return zh ? "送杆杆身指向" : "Shaft in the follow-through"
        case .pattern: return zh ? "每杆同样的路线" : "Same pattern each swing"
        case .tempo: return zh ? "节奏" : "Tempo"
        }
    }

    static func fault(_ f: Finding, _ h: Handedness, _ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        let t = trail(h, lang), l = lead(h, lang)
        switch f.check {
        case .drillTurnBack:
            return zh ? "上杆只动了手，肩膀没转。用胸椎转过去，肩膀带着手到L。"
                : "Only your arms went back. Turn your chest so the shoulders carry the hands to the L."
        case .drillTurnThrough:
            return zh ? "送杆肩膀没转过去，手在捞。胸椎转回来，肩膀带着手送出去。"
                : "Your shoulders stopped going through and the hands flipped. Turn your chest through and let it carry the hands."
        case .drillLBack, .drillLThrough:
            let back = f.check == .drillLBack
            if f.variant == .pastL {
                return zh ? (back ? "上杆过了L，变成大挥杆了，停在L就好。" : "送杆过了L，停在L就好。")
                    : (back ? "You went past the L into a full backswing. Stop at the L." : "You went past the L. Stop at the L.")
            }
            return zh ? (back ? "上杆没到L，手腕立起来，手臂抬到和地面平行。"
                         : "送杆没到L，顺着杆头的惯性送到另一边，手腕立起来。")
                : (back ? "Short of the L going back. Set the wrist up and get the arm level with the ground."
                   : "Short of the L going through. Let the club head's weight carry you to the other L.")
        case .clubheadP2:
            return zh ? "P2 杆头跑到手后面了。杆身和地面平行时，杆头要和手重叠，或者稍微在手前面。"
                : "At P2 the club head got behind your hands. With the shaft level, keep it over your hands or just outside them."
        case .drillSteadyBase:
            return zh ? "下盘动太多，保持轴心稳定，只靠转肩。"
                : "Too much lower body. Keep a steady axis and let the shoulders do the turning."
        case .postureAtImpact:
            return zh ? "击球时站起来了，胸口保持朝下。" : "You stood up through impact. Keep your chest down."
        case .postureAfterImpact:
            return zh ? "击球后太早站起来，前倾保持到三点以后。"
                : "You stood up too soon after impact. Hold your posture until your arms are up."
        case .handsAboveHead:
            return zh ? "顶点手举得太高，明显超过头了，停在\(t)肩上方就够。"
                : "Hands went well above your head at the top. Stop over your \(t) shoulder."
        case .hipLine:
            return zh ? "屁股离开臀线，往球的方向顶了，贴着臀线转。"
                : "Your hips moved toward the ball. Keep your butt on the line."
        case .topOverAnkle:
            if f.variant == .behindAnkle {
                return zh ? "顶点手在\(t)脚踝后面，太往身后了。"
                    : "At the top your hands were behind your \(t) ankle. Too deep."
            }
            return zh ? "顶点手超出\(t)脚踝线，太往外了。"
                : "At the top your hands were out past your \(t) ankle. Keep them over it."
        case .leadArmPlane:
            if f.variant == .armFlat {
                return zh ? "顶点\(l)臂比起始杆身线平，手太低、上杆太平了。\(l)臂要和准备时的杆身平行。"
                    : "At the top your \(l) arm was flatter than the address shaft line: hands too low, too flat. Match the arm to the shaft line."
            }
            return zh ? "顶点\(l)臂比起始杆身线陡，手举太高了。\(l)臂要和准备时的杆身平行。"
                : "At the top your \(l) arm was steeper than the address shaft line: hands too high. Match the arm to the shaft line."
        case .clubAboveHead:
            return zh ? "顶点杆头掉到手下面了。上杆到顶点，杆头要留在手的上方，不能低过手。"
                : "At the top the club head dropped below your hands. Keep it up, never lower than the hands."
        case .trailForearm:
            if f.variant == .leanBack {
                return zh ? "顶点\(t)前臂往身后倒了。\(t)前臂要接近垂直地面，手在\(t)肘正上方。"
                    : "At the top your \(t) forearm leaned back behind you. Keep it close to vertical, hands straight above the elbow."
            }
            return zh ? "顶点\(t)前臂往球的方向倒了，手跑到肘外面。\(t)前臂要接近垂直地面。"
                : "At the top your \(t) forearm leaned out toward the ball. Keep it close to vertical, hands straight above the elbow."
        case .hipSway:
            return zh ? "屁股往\(t)晃了，要转不要平移。" : "Your hips slid to the \(t). Turn, don't sway."
        case .hangingBack:
            return zh ? "重心留在后面了，击球时转到\(l)脚。"
                : "Weight stayed back. Get onto your \(l) side by impact."
        case .headSway:
            if f.variant == .lunged {
                return zh ? "头往目标方向冲了，保持在球的后面。" : "Your head lunged toward the target. Stay behind the ball."
            }
            return zh ? "头往\(t)移太多了。" : "Your head moved too far to the \(t)."
        case .headHeight:
            if f.variant == .rose {
                return zh ? "头抬早了，击球送杆后才能抬头。"
                    : "Your head came up early. Keep it down until the club is through."
            }
            return zh ? "头往下沉了，保持头的高度。" : "Your head dipped. Keep your head height."
        case .leadArmBent:
            return zh ? "顶点\(l)臂弯了，伸直但不要锁死。" : "Your \(l) arm bent at the top. Keep it straight, not locked."
        case .leadArmShoulders:
            if f.variant == .belowShoulders {
                return zh ? "顶点\(l)臂掉到肩膀那条线下面了。\(l)臂要和两个肩膀连成一条线。"
                    : "At the top your \(l) arm sagged below your shoulder line. Keep it in line with your shoulders."
            }
            return zh ? "顶点\(l)臂抬到肩膀那条线上面了，手举太高。\(l)臂要和两个肩膀连成一条线。"
                : "At the top your \(l) arm lifted above your shoulder line. Keep it in line with your shoulders."
        case .gripKnee:
            return zh ? "下杆时手和\(t)膝之间的空间少了\(Int((-f.value * 100).rounded()))%，\(t)膝往球的方向顶了。给手留出空间，\(t)膝往\(l)膝方向转。"
                : "Coming down, the room between your hands and \(t) knee shrank \(Int((-f.value * 100).rounded()))%. Give your hands room: turn your \(t) knee toward your \(l) knee, not toward the ball."
        case .trailElbowDown:
            return zh ? "顶点\(t)肘往后翘起来了，肘尖要指向地面。"
                : "At the top your \(t) elbow pointed back instead of down. Point it at the ground."
        case .flyingElbow:
            return zh ? "顶点\(t)手肘飞起来了，比\(l)肘还高。\(t)肘朝下，保持手臂三角形。"
                : "At the top your \(t) elbow flew up above your \(l) elbow. Keep it pointing down and the arm triangle whole."
        case .armTriangle:
            return zh ? "顶点手臂三角形塌了，两肘夹得太近。保持两肘之间的宽度。"
                : "At the top your arm triangle folded: your elbows came too close together. Keep the width between them."
        case .trailElbow:
            return zh ? "\(t)手肘卡在身后了，让它落到\(t)髋前面。"
                : "Your \(t) elbow got stuck behind you. Let it drop in front of your \(t) hip."
        case .shaftBackswing:
            return zh ? "上杆手臂平行时，杆身指到球外面了。要陡一点，指向球的内侧。"
                : "Going back, the shaft pointed outside the ball. Keep it steep, pointing inside the ball."
        case .shaftDownswing:
            return zh ? "下杆时杆身还是太陡。让它变浅，指到球的外侧。"
                : "Coming down, the shaft stayed steep. Let it shallow so it points outside the ball."
        case .handsOnPlane:
            if f.variant == .belowLine {
                return zh ? "下杆时手掉到平面线下面太多了。" : "Coming down, your hands dropped well under the plane line."
            }
            return zh ? "下杆时手在平面线上面，杆要沿着那条线下来。"
                : "Coming down, your hands were above the plane line. Bring the club down on the line."
        case .shaftFollowThrough:
            return zh ? "送杆时杆身指到球外面了。继续转身，让杆陡着出去，指回球的内侧。"
                : "In the follow-through the shaft pointed outside the ball. Keep turning and exit steep, back inside the ball."
        case .pattern:
            return zh ? "这杆的路线和上一杆不一样。" : "That swing took a different path from the last one."
        case .tempo:
            let r = String(format: "%.1f", f.value)
            return zh ? "上杆太快，节奏\(r)比1。" : "Quick backswing. Tempo \(r) to 1."
        }
    }

    static func drill(_ check: CheckID, _ h: Handedness, _ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        let t = trail(h, lang), l = lead(h, lang)
        switch check {
        case .drillTurnBack, .drillTurnThrough:
            return zh ? "练习：放慢，先转肩，感觉是肩带手，手腕在这个过程里自然立起来、翻过去。"
                : "Drill: go slowly and turn the shoulders first. Feel the shoulders carry the hands while the wrist sets and turns over on its own."
        case .drillLBack, .drillLThrough:
            return zh ? "练习：在两边的L各停一下，看手臂和杆是不是成直角，前臂顺着杆头重量自然翻转，不要主动翻。"
                : "Drill: pause at each L and check the arm and club make a right angle. Let the forearm turn over with the club head's weight, don't roll it."
        case .clubheadP2:
            return zh ? "练习：慢慢上杆，杆身和地面平行时停住，从身后看杆头要挡住手，或者稍微在手外侧，不要往身后拉。"
                : "Drill: take it back slowly and stop with the shaft level. From behind, the club head should hide your hands or sit just outside them, not pulled behind you."
        case .drillSteadyBase:
            return zh ? "练习：双脚站稳，下半身几乎不动，只用稳定的轴心转肩去打球。"
                : "Drill: plant your feet, keep the lower body almost still, and swing with just a steady axis and the shoulder turn."
        case .postureAtImpact:
            return zh ? "练习：击球时感觉胸口一直对着球。" : "Drill: feel your chest stay over the ball through impact."
        case .postureAfterImpact:
            return zh ? "练习：送杆到三点之前，保持身体前倾。" : "Drill: hold your spine angle until your arms reach 3 o'clock."
        case .handsAboveHead:
            return zh ? "练习：做四分之三上杆，手停在\(t)肩上方。"
                : "Drill: make three-quarter backswings, hands stopping over your \(t) shoulder."
        case .hipLine:
            return zh ? "练习：屁股贴着墙或椅子挥杆，不要离开。"
                : "Drill: set up with your butt touching a chair and keep it there."
        case .topOverAnkle:
            return zh ? "练习：对着镜子停在顶点，看手是不是在\(t)脚踝正上方。"
                : "Drill: pause at the top and check your hands are straight above your \(t) ankle."
        case .leadArmPlane:
            return zh ? "练习：准备时记住杆身的角度，慢慢上杆停在顶点，从身后看\(l)臂和那条线平行。"
                : "Drill: note the shaft angle at address, swing slowly to the top and stop; from behind, your \(l) arm should match that line."
        case .clubAboveHead:
            return zh ? "练习：上杆到顶点停两秒，感觉杆头指向天空、在手的上方，不要让杆的重量把它带下去。"
                : "Drill: swing to the top and hold for two seconds. Feel the club head pointing at the sky above your hands, not sagging with its weight."
        case .trailForearm:
            return zh ? "练习：像托盘子一样，顶点时\(t)手掌朝天、\(t)前臂竖直，手在\(t)肘正上方。"
                : "Drill: like carrying a tray, at the top your \(t) palm faces the sky and the forearm stands straight up, hands over the elbow."
        case .hipSway:
            return zh ? "练习：\(t)髋旁边放个球包，转身不要碰到。"
                : "Drill: put a bag against your \(t) hip and turn without bumping it."
        case .hangingBack:
            return zh ? "练习：收杆时重心在\(l)脚，\(t)脚只有脚尖着地。"
                : "Drill: finish with your weight on your \(l) foot and \(t) toe down."
        case .headSway:
            return zh ? "练习：击球时头保持在球的后面。" : "Drill: keep your head behind the ball through impact."
        case .headHeight:
            return zh ? "练习：眼睛一直盯着球的后面，高度不变。" : "Drill: keep your eyes level on the back of the ball."
        case .leadArmBent:
            return zh ? "练习：上杆做宽一点，感觉\(l)臂把杆推开。"
                : "Drill: make the backswing wider; feel your \(l) arm push the club away."
        case .leadArmShoulders:
            return zh ? "练习：上杆到顶点停住，从身后看，\(l)臂顺着两个肩膀的连线伸出去，不高也不低。"
                : "Drill: stop at the top and check from behind: your \(l) arm runs straight on from the line across your shoulders."
        case .gripKnee:
            return zh ? "练习：\(t)膝外侧靠一根杆子或椅背挥杆，下杆时\(t)膝往\(l)膝转，不要往前碰到它，屁股贴着臀线。"
                : "Drill: set a stick or chair against the outside of your \(t) knee; coming down turn the knee toward your \(l) knee without pushing it forward, butt on the line."
        case .trailElbowDown:
            return zh ? "练习：像端盘子一样，顶点时\(t)肘尖指着地面，\(t)前臂竖直，手在\(t)脚踝正上方。"
                : "Drill: like carrying a tray, at the top your \(t) elbow points at the ground and the forearm stands up over your \(t) ankle."
        case .flyingElbow:
            return zh ? "练习：两肘之间夹一个球或毛巾上杆，到顶点不要掉，\(t)肘一直朝地面。"
                : "Drill: hold a ball or towel between your elbows going back, keep it there at the top, \(t) elbow pointing at the ground."
        case .armTriangle:
            return zh ? "练习：上杆时手臂和胸口一起转，感觉两肘的距离从准备到顶点不变。"
                : "Drill: turn your chest and arms together going back; feel the space between your elbows stay the same to the top."
        case .trailElbow:
            return zh ? "练习：下杆时\(t)手肘往\(t)裤袋方向落。"
                : "Drill: start down with your \(t) elbow moving toward your \(t) pocket."
        case .shaftBackswing, .shaftDownswing, .handsOnPlane:
            return zh ? "练习：在身后沿平面线插一根校准杆，上杆从杆上面过，下杆从杆下面过。"
                : "Drill: stick an alignment rod in the ground behind you along the plane line. Swing over it going back and under it coming down."
        case .shaftFollowThrough:
            return zh ? "练习：击球后胸口继续转，让杆往\(l)上方陡着出去。"
                : "Drill: keep your chest turning after impact so the club exits steeply up to your \(l)."
        case .pattern:
            return zh ? "练习：选一个固定球路，用同样的感觉连打十球。"
                : "Drill: pick one stock shot and hit it ten times in a row with the same feel."
        case .tempo:
            return zh ? "练习：上杆数一二三，下杆数四。" : "Drill: count one, two, three going back, four coming down."
        }
    }

    static func handSpeed(_ speed: Double, change: Double?, _ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        let v = Int(SpeedUnit.value(speed, lang).rounded())
        var text = zh ? "手速\(v)公里" : "Hand speed \(v) miles an hour"
        if let change {
            let d = Int(abs(SpeedUnit.value(change, lang)).rounded())
            if d >= 1 {
                text += zh ? (change > 0 ? "，比最近平均快\(d)" : "，比最近平均慢\(d)")
                    : (change > 0 ? ", \(d) faster than your recent average" : ", \(d) slower than your recent average")
            }
        }
        return text + (zh ? "。" : ".")
    }

    static func framing(_ issue: FramingIssue, _ lang: CoachLanguage) -> String {
        let zh = lang == .zh
        switch issue {
        case .noGolfer: return zh ? "请站到画面里。" : "Step into the frame."
        case .feetMissing: return zh ? "看不到你的脚，把手机往后放一点。" : "I can't see your feet. Move the phone back."
        case .headMissing: return zh ? "看不到你的头，把手机往上调或往后放。" : "I can't see your head. Tilt the phone up or move it back."
        case .tooFar: return zh ? "离得太远了，把手机放近一点。" : "You're too far away. Move the phone closer."
        case .outOfFrame: return zh ? "你在画面边上，站到中间。" : "You're at the edge of the picture. Move to the middle."
        }
    }

    /// The measurement for the screen, e.g. "12°", "6% of height", "2.8 : 1".
    static func value(_ f: Finding, _ lang: CoachLanguage) -> String {
        if f.check == .clubheadP2 {
            let pct = String(format: "%.0f%%", abs(f.value) * 100)
            if f.variant == .overHands { return lang == .zh ? "和手重叠" : "over the hands" }
            if lang == .zh { return f.value >= 0 ? "手前 \(pct)" : "手后 \(pct)" }
            return f.value >= 0 ? "\(pct) outside the hands" : "\(pct) behind the hands"
        }
        if f.check == .clubAboveHead {
            let pct = String(format: "%.0f%%", abs(f.value) * 100)
            if lang == .zh { return f.value >= 0 ? "手上方 \(pct)" : "手下方 \(pct)" }
            return f.value >= 0 ? "\(pct) above the hands" : "\(pct) below the hands"
        }
        if f.check == .trailForearm {
            let deg = String(format: "%.0f°", abs(f.value))
            if lang == .zh { return f.value >= 0 ? "往外倒 \(deg)" : "往后倒 \(deg)" }
            return f.value >= 0 ? "\(deg) out" : "\(deg) back"
        }
        if f.check == .leadArmShoulders {
            let deg = String(format: "%.0f°", abs(f.value))
            if lang == .zh { return f.value >= 0 ? "高 \(deg)" : "低 \(deg)" }
            return f.value >= 0 ? "\(deg) above" : "\(deg) below"
        }
        if f.check == .gripKnee {
            return String(format: "%+.0f%%", f.value * 100)
        }
        if f.check == .trailElbowDown {
            let deg = String(format: "%.0f°", abs(f.value))
            if lang == .zh { return f.value >= 0 ? "往后 \(deg)" : "往前 \(deg)" }
            return f.value >= 0 ? "\(deg) back" : "\(deg) forward"
        }
        if f.check == .leadArmPlane {
            let deg = String(format: "%.0f°", abs(f.value))
            if lang == .zh { return f.value >= 0 ? "陡 \(deg)" : "平 \(deg)" }
            return f.value >= 0 ? "\(deg) steeper" : "\(deg) flatter"
        }
        if f.check == .drillLBack || f.check == .drillLThrough {
            // Hand above or below the shoulder line.
            let pct = String(format: "%.0f%%", abs(f.value) * 100)
            if lang == .zh { return f.value >= 0 ? "肩上 \(pct)" : "肩下 \(pct)" }
            return f.value >= 0 ? "\(pct) above shoulders" : "\(pct) below shoulders"
        }
        switch f.check.unit {
        case .degrees: return String(format: "%.0f°", f.value)
        case .ratio: return String(format: "%.1f : 1", f.value)
        case .bodyHeight:
            let pct = String(format: "%.0f%%", abs(f.value) * 100)
            return lang == .zh ? "身高的\(pct)" : "\(pct) of height"
        }
    }

    static func okText(_ lang: CoachLanguage) -> String { lang == .zh ? "很好" : "Good" }
}
