import Foundation
import Combine

@MainActor
final class CarStore: ObservableObject {
    @Published var state = VehicleState()
    @Published var cars: [CarSummary] = []
    @Published var isLoading = false
    @Published var errorText: String?

    /// 每一步调用的结果摘要，调试页展示
    @Published var stepLog: [String] = []
    /// 正在进行的步骤，避免调试页看起来「只有一个接口」
    @Published var currentStep: String?
    /// 每个接口的原始响应，调试页展示
    @Published var dumps: [DumpEntry] = []
    /// 上一次运行落盘的 trace，App 被回收后调试页仍能看到
    @Published var lastRunLog: [String] = []
    /// current/user 的 data，用来给探测取 userId 等候选参数
    private var lastUserPayload: [String: Any] = [:]
    /// 手动指定的 carId（列表接口一直返回空时用来兜底，写进 UserDefaults）
    @Published var manualCarId: String = UserDefaults.standard.string(forKey: "manual_car_id") ?? ""

    init() { loadLastTrace() }

    struct DumpEntry: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    /// 车控票（/api-auth/oauth/user/mmsToken 下发），car/data 与车控接口都要带
    private(set) var mmsToken: String?
    /// 本次链路里失败的接口，用于把原因写进界面提示
    private var failureNotes: [String] = []
    private var autoTask: Task<Void, Never>?

    // MARK: - 完整链路

    /// 登录后跑一遍：当前用户（含车辆）→ 车控票 → 车详拿 carId → 车况
    /// 原版的 user/cars 接口经常回「排队中」，这里不再强依赖它
    func bootstrap() async {
        isLoading = true
        errorText = nil
        resetDiagnostics()
        defer { isLoading = false }

        var vin: String?

        // 1. 当前用户：data.vehicleUserRelations 里就有 vin / 车牌 / 车系
        //    这一步无论解析成不成功都不许直接中断，后面还要靠 user/cars 兜底
        if let user = await step("current/user", { try await APIClient.shared.get("/api-auth/oauth/current/user") }) {
            let payload = JK.payload(user)
            lastUserPayload = payload
            var relations = (payload["vehicleUserRelations"] as? [[String: Any]]) ?? []
            if relations.isEmpty { relations = (user["vehicleUserRelations"] as? [[String: Any]]) ?? [] }
            if relations.isEmpty { relations = JK.listWithVin(in: user) }

            let picked = relations.first(where: { isDefaultCar($0) }) ?? relations.first
            if let picked, let v = JK.str(picked, ["vin", "VIN"]) {
                vin = v
                if let car = CarSummary(json: picked) {
                    cars = [car]
                } else if let car = CarSummary(json: ["vin": v]) {
                    cars = [car]
                }
                log("车辆", "共 \(relations.count) 台 · " + (JK.str(picked, ["licensePlateNumber", "modelName", "series"]) ?? v))
            } else {
                let keys = payload.keys.sorted().prefix(14).joined(separator: ",")
                log("车辆", "current/user 里没取到 vin（\(relations.count) 条关联）· 顶层键：\(keys)")
            }
        }

        // 2. 车控票：body 只有 {vin}
        if aborted() { return }
        if let v = vin {
            await pause()
            if let resp = await step("mmsToken", { try await APIClient.shared.post("/api-auth/oauth/user/mmsToken", body: ["vin": v]) }) {
                if let t = JK.str(JK.payload(resp), ["access_token", "accessToken", "token"]) {
                    mmsToken = t
                    log("车控票", "已获取")
                } else {
                    log("车控票", "未返回，沿用登录 token")
                }
            }
        }

        // 2a. iov 车详：carId 最稳的来源
        //     GET https://m.iov.changan.com.cn/app-third/api/v2/car/get-detail-by-vin?token=<车控票>&vin=<vin>&type=5
        //     （探测 Q 实测 code 0，data 里 42 个键）
        if aborted() { return }
        let detailTicket = mmsToken ?? APIClient.shared.token ?? ""
        if let v = vin, !detailTicket.isEmpty, cars.first?.carId.isEmpty != false {
            await pause()
            if let detailJSON = await step("iov·detail-by-vin", {
                try await APIClient.shared.iovGet("/app-third/api/v2/car/get-detail-by-vin",
                                                   query: ["token": detailTicket, "vin": v, "type": "5"])
            }) {
                if !dumps.contains(where: { $0.title == "iov·detail-by-vin" }) {
                    dumps.append(DumpEntry(title: "iov·detail-by-vin", text: JK.pretty(detailJSON)))
                }
                let d = JK.payload(detailJSON)
                if let carId = JK.str(d, ["carId", "id", "car_id"]), !carId.isEmpty {
                    if var car = cars.first {
                        car.carId = carId
                        cars = [car]
                    } else if let car = CarSummary(json: ["carId": carId, "vin": v]) {
                        cars = [car]
                    }
                    log("carId", carId)
                } else {
                    let keys = d.keys.sorted().prefix(12).joined(separator: ",")
                    log("carId", "车详没给 carId · 键：\(keys)")
                }
            }
        }

        // 2b. iov 网关的车辆列表：carId 的真正来源
        //     GET https://m.iov.changan.com.cn/app-third/api/user/cars?token=<车控票>&type=0
        if aborted() { return }
        let manual = manualCarId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty, var car = cars.first {
            car.carId = manual
            cars = [car]
            log("carId", "手动指定 \(manual)")
        }
        let tokenForIov = mmsToken ?? APIClient.shared.token ?? ""
        for attempt in 0..<2 {
            if cars.first?.carId.isEmpty == false { break }
            if attempt > 0 { await gsleep(2) }
            if tokenForIov.isEmpty { break }
            await pause()
            if let listJSON = await step(attempt == 0 ? "iov·user/cars" : "iov·user/cars 重试", {
                try await APIClient.shared.iovGet("/app-third/api/user/cars",
                                                   query: ["token": tokenForIov, "type": "0"],
                                                   token: tokenForIov)
            }) {
                if !dumps.contains(where: { $0.title == "iov·user/cars" }) {
                    dumps.append(DumpEntry(title: "iov·user/cars", text: JK.pretty(listJSON)))
                }
                let dicts = parseIovCars(listJSON)
                let parsed = dicts.compactMap { CarSummary(json: $0) }
                if !parsed.isEmpty {
                    let preferred = dicts.first(where: { isDefaultCar($0) }).flatMap { CarSummary(json: $0) }
                        ?? parsed.first(where: { $0.vin == vin }) ?? parsed.first
                    if let preferred {
                        cars = [preferred] + parsed.filter { $0.carId != preferred.carId }
                    } else {
                        cars = parsed
                    }
                    let hasCarId = cars.first?.carId.isEmpty == false
                    log("iov 车辆", "\(parsed.count) 台 · carId " + (hasCarId ? cars.first!.carId : "无"))
                } else {
                    let payloadKeys = JK.payload(listJSON).keys.sorted().prefix(8).joined(separator: ",")
                    let itemKeys = JK.carDicts(in: listJSON).first.map { d in
                        d.keys.sorted().prefix(10).joined(separator: ",")
                    } ?? "无车辆条目"
                    log("iov 车辆", "解析为空 · 外层键：\(payloadKeys) · 条目键：\(itemKeys)")
                }
            }
        }

        // 3. 车辆列表：carId 的主要来源（原版就是 form token=车控票, type=0）
        if aborted() { return }
        var tokensToTry = [mmsToken, APIClient.shared.token].compactMap { $0 }.filter { !$0.isEmpty }
        if tokensToTry.isEmpty { tokensToTry = [""] }

        for (index, tk) in tokensToTry.enumerated() {
            if aborted() { return }
            if cars.first?.carId.isEmpty == false { break }
            await pause()
            let title = index == 0 ? "user/cars" : "user/cars(登录token)"
            guard let listJSON = await step(title, {
                try await APIClient.shared.postForm("/app-third/api/user/cars", fields: ["token": tk, "type": "0"])
            }) else { continue }

            let dicts = JK.carDicts(in: listJSON)
            let parsed = dicts.compactMap { CarSummary(json: $0) }
            guard !parsed.isEmpty else {
                log("车辆列表", "解析为空")
                continue
            }
            let preferred = dicts.first(where: { isDefaultCar($0) }).flatMap { CarSummary(json: $0) }
                ?? parsed.first(where: { $0.vin == vin })
            if let preferred { cars = [preferred] + parsed.filter { $0.carId != preferred.carId } } else { cars = parsed }
            log("车辆列表", "\(parsed.count) 台 · carId " + ((cars.first?.carId.isEmpty == false) ? "有" : "无"))
        }

        // 3b. 列表没给 carId：按 vin 查车详（token 同样用车控票，失败再退登录 token）
        if aborted() { return }
        if cars.first?.carId.isEmpty != false, let v = vin {
            for (index, tk) in tokensToTry.enumerated() {
                if aborted() { return }
                if cars.first?.carId.isEmpty == false { break }
                await pause()
                let title = index == 0 ? "detail-by-vin" : "detail-by-vin(登录token)"
                guard let detail = await step(title, {
                    try await APIClient.shared.postForm(
                        "/app-third/api/v2/car/get-detail-by-vin",
                        fields: ["token": tk, "vin": v, "type": "5"]
                    )
                }) else { continue }

                let d = JK.payload(detail)
                let carId = JK.str(d, ["carId"]) ?? JK.str(JK.sub(d, "carInfo"), ["carId"])
                if let carId, var car = cars.first {
                    car.carId = carId
                    cars = [car]
                    log("carId", carId)
                } else {
                    let keys = d.keys.sorted().prefix(10).joined(separator: ",")
                    log("carId", "未返回 · 键：\(keys)")
                }
            }
        }

        // 3c. 还是没 carId：拿 vin 当 carId 试一次，成不成至少能看清是参数不被认还是别的问题
        if aborted() { return }
        if cars.first?.carId.isEmpty != false, let v = vin, var car = cars.first {
            car.carId = v
            cars = [car]
            log("carId", "改用 vin 兜底试车况")
        }

        // 4. 车况
        if aborted() { return }
        await refreshState()

        // 没 carId 时把失败原因直接写进错误提示，截图就能看出卡在哪个接口
        if cars.first?.carId.isEmpty != false {
            let reason = failureNotes.isEmpty ? "各接口都没返回 carId" : failureNotes.joined(separator: "；")
            errorText = "没拿到 carId —— " + String(reason.prefix(150))
        }
    }

    /// 手动填的 carId 优先用（列表接口返回空时的兜底）
    func applyManualCarId() async {
        let trimmed = manualCarId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: "manual_car_id")
        if var car = cars.first {
            car.carId = trimmed
            cars = [car]
        } else {
            let vin = state.vin.isEmpty ? "" : state.vin
            if let car = CarSummary(json: ["carId": trimmed, "vin": vin]) { cars = [car] }
        }
        log("carId", "手动指定 \(trimmed)")
        await refreshState()
    }

    /// iov 的车辆列表：正规结构是 {data: {carList: [...]}}，
    /// 也兼容 data 本身就是数组 / list / records / cars 这几种写法。
    private func parseIovCars(_ json: [String: Any]) -> [[String: Any]] {
        let data = json["data"] ?? json
        if let list = data as? [[String: Any]], !list.isEmpty { return list }
        if let dict = data as? [String: Any] {
            for key in ["carList", "list", "records", "cars", "rows", "dataList"] {
                if let list = dict[key] as? [[String: Any]], !list.isEmpty { return list }
            }
            if dict["carId"] != nil || dict["vin"] != nil { return [dict] }
        }
        return JK.carDicts(in: json)
    }

    /// 调试用：iov 车辆列表参数/令牌的各种组合，看哪种能返回车辆
    func probeCarsParams() async {
        let mms = mmsToken ?? ""
        let login = APIClient.shared.token ?? ""
        let vin = cars.first?.vin ?? "LVRHDCEMXSN014650"
        let iov = "https://m.iov.changan.com.cn"
        let path = iov + "/app-third/api/user/cars"

        log("参数探测", "开始 · 车控票\(mms.isEmpty ? "空" : "有") · 登录token\(login.isEmpty ? "空" : "有") · vin \(vin)")

        log("参数探测", await APIClient.shared.probe("H type=1", method: "GET",
            urlString: path + "?token=" + mms + "&type=1", tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("I 无type", method: "GET",
            urlString: path + "?token=" + mms, tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("J type=2", method: "GET",
            urlString: path + "?token=" + mms + "&type=2", tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("K 登录token type=0", method: "GET",
            urlString: path + "?token=" + login + "&type=0", tokenHeader: login, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("L car/data carId=vin", method: "POST",
            urlString: iov + "/app-third/api/car/data",
            form: ["carId": vin, "keys": "*", "token": mms], tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("M car/data carId=vin GET", method: "GET",
            urlString: iov + "/app-third/api/car/data?carId=" + vin + "&keys=*&token=" + mms,
            tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("N1 只带token头", method: "GET",
            urlString: iov + "/app-third/api/user/cars?type=0",
            tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("N2 只带query token", method: "GET",
            urlString: iov + "/app-third/api/user/cars?token=" + mms + "&type=0",
            iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("O 带vin参数", method: "GET",
            urlString: iov + "/app-third/api/user/cars?token=" + mms + "&type=0&vin=" + vin,
            tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("P iov detail-by-vin POST", method: "POST",
            urlString: iov + "/app-third/api/v2/car/get-detail-by-vin",
            form: ["token": mms, "vin": vin, "type": "5"], tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("Q iov detail-by-vin GET", method: "GET",
            urlString: iov + "/app-third/api/v2/car/get-detail-by-vin?token=" + mms + "&vin=" + vin + "&type=5",
            tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("R 分页参数", method: "GET",
            urlString: iov + "/app-third/api/user/cars?token=" + mms + "&type=0&pageNum=1&pageSize=20",
            tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("S isNev=1", method: "GET",
            urlString: iov + "/app-third/api/user/cars?token=" + mms + "&type=0&isNev=1",
            tokenHeader: mms, iovHeaders: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("T1 只vcs-app-id+query", method: "GET",
            urlString: iov + "/app-third/api/user/cars?token=" + mms + "&type=0",
            iovMinimal: true))
        await gsleep(2)

        log("参数探测", await APIClient.shared.probe("T2 只vcs-app-id+token头", method: "GET",
            urlString: iov + "/app-third/api/user/cars?type=0",
            tokenHeader: mms, iovMinimal: true))
        await gsleep(2)

        let userId = JK.str(lastUserPayload, ["userId", "iovUserId", "memberId", "id"]) ?? ""
        log("参数探测", "current/user 取到的 userId：\(userId.isEmpty ? "无" : userId)")
        if !userId.isEmpty {
            log("参数探测", await APIClient.shared.probe("U1 带userId", method: "GET",
                urlString: iov + "/app-third/api/user/cars?token=" + mms + "&type=0&userId=" + userId,
                iovMinimal: true))
        }
        log("参数探测", "结束")
    }

    /// 调试用：把几个可能的 carId 来源逐个打一遍，一行一条结果
    func probeCarIdSources() async {
        let mms = mmsToken
        let login = APIClient.shared.token
        let t = mms ?? login ?? ""
        let vin = cars.first?.vin ?? ""
        log("探测", "开始 · token=\(mms != nil ? "车控票" : "登录token") · vin=\(vin.isEmpty ? "空" : vin)")

        let base = "https://appapi.changan-mazda.com.cn"
        let iov = "https://m.iov.changan.com.cn"

        log("探测", await APIClient.shared.probe("A appapi·user/cars·form", method: "POST",
            urlString: base + "/app-third/api/user/cars", form: ["token": t, "type": "0"]))
        await gsleep(2.5)

        log("探测", await APIClient.shared.probe("B appapi·user/cars·get", method: "GET",
            urlString: base + "/app-third/api/user/cars?token=" + t + "&type=0"))
        await gsleep(2.5)

        if !vin.isEmpty {
            log("探测", await APIClient.shared.probe("C appapi·detail-by-vin", method: "POST",
                urlString: base + "/app-third/api/v2/car/get-detail-by-vin",
                form: ["token": t, "vin": vin, "type": "5"]))
            await gsleep(2.5)
        }

        log("探测", await APIClient.shared.probe("D appapi·memberVehicle", method: "POST",
            urlString: base + "/api-user/carManager/memberVehicle"))
        await gsleep(2.5)

        log("探测", await APIClient.shared.probe("E iov·user/cars·GET", method: "GET",
            urlString: iov + "/app-third/api/user/cars?token=" + t + "&type=0",
            tokenHeader: t, iovHeaders: true))
        await gsleep(2.5)

        log("探测", await APIClient.shared.probe("G iov·user/cars·POST", method: "POST",
            urlString: iov + "/app-third/api/user/cars", form: ["token": t, "type": "0"],
            tokenHeader: t, iovHeaders: true))
        await gsleep(2.5)

        log("探测", await APIClient.shared.probe("F iov·car/data·form", method: "POST",
            urlString: iov + "/app-third/api/car/data",
            form: ["carId": cars.first?.carId ?? "", "keys": "*", "token": t],
            bearer: login, tokenHeader: t, iovHeaders: true))
        log("探测", "结束")
    }

    /// Task 被系统取消（切页面 / App 进后台）时后续步骤不会执行，这里显式留痕
    private func aborted() -> Bool {
        if Task.isCancelled {
            log("链路", "已取消，后续步骤未执行（点「重新拉取全部接口」重试）")
            return true
        }
        return false
    }

    private func isDefaultCar(_ d: [String: Any]) -> Bool {
        if let b = d["isDefault"] as? Bool { return b }
        if let i = d["isDefault"] as? Int { return i == 1 }
        if let s = d["isDefault"] as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    /// 只刷车况（/app-third/api/car/data），定时器与下拉刷新都走这里
    func refreshState() async {
        guard let car = cars.first else { return }
        guard !car.carId.isEmpty else {
            errorText = "缺少 carId，无法拉取车况"
            return
        }
        let ticket = mmsToken ?? APIClient.shared.token ?? ""

        do {
            // 接口指南（EZ-60 实测）：car/data 在 iov 网关上是 POST 表单 carId + keys=* + token。
            // 依次退：iov POST → appapi POST → appapi GET。
            var json: [String: Any]
            do {
                json = try await APIClient.shared.iovPostForm("/app-third/api/car/data", fields: [
                    "carId": car.carId,
                    "keys": "*",
                    "token": ticket
                ], token: ticket)
            } catch {
                do {
                    json = try await APIClient.shared.postForm("/app-third/api/car/data", fields: [
                        "carId": car.carId,
                        "keys": "*",
                        "token": ticket
                    ])
                } catch {
                    json = try await APIClient.shared.get(
                        "/app-third/api/car/data",
                        query: [
                            "carId": car.carId,
                            "token": ticket,
                            "keys": "*",
                            "isNev": "0"
                        ]
                    )
                }
            }
            if !dumps.contains(where: { $0.title == "car/data" }) {
                dumps.append(DumpEntry(title: "car/data", text: JK.pretty(json)))
            }
            applyState(json)
            errorText = nil
        } catch {
            errorText = await NetDiag.describe(error)
        }
    }

    /// 每 30 秒自动刷新一次，进后台自动暂停
    func startAutoRefresh() {
        stopAutoRefresh()
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                await gsleep(30)
                guard let self else { return }
                if Task.isCancelled { return }
                await self.refreshState()
            }
        }
    }

    func stopAutoRefresh() {
        autoTask?.cancel()
        autoTask = nil
    }

    // MARK: - 解析

    private func applyState(_ json: [String: Any]) {
        let d = JK.payload(json)
        let air = JK.sub(d, "air")

        state.carId = cars.first?.carId ?? ""
        state.vin = cars.first?.vin ?? ""

        state.soc = JK.int(d, ["socDsp", "soc"]).map { clamp($0, 0, 100) }

        // 续航：先看顶层，再退回 resiMilgInfo 子对象
        state.rangeKm = JK.int(d, ["remainPowerMile", "remainMile", "remainedPowerMile", "remainPower"])
            ?? JK.int(JK.sub(d, "resiMilgInfo"), ["vcuResiMilg", "resiMilg"])

        state.fuelPercent = JK.int(d, ["remainingFuel"]).map { clamp($0, 0, 100) }
        state.fuelLiter = JK.dbl(d, ["fuelLeftover"])
        state.fuelRangeKm = JK.int(d, ["remainedOilMile", "remainOilMile"])

        // 门锁：原版 h==1 视为已解锁，其余都算锁上
        if let lock = JK.int(d, ["driverDoorLock", "leftFrontDoorLock"]) {
            state.locked = (lock != 1)
        }

        // 空调开关：EZ-60 实测只有 airConditioningHairRatings 可信（0 关 / 1 开）；
        // airStatus 与 air.status 开关都返回 0，只能当兜底。
        let acFlag = JK.int(d, ["airConditioningHairRatings"])
            ?? JK.int(d, ["airStatus"])
            ?? JK.int(air, ["status"])
        if let acFlag { state.acOn = (acFlag == 1) }

        let rawTemp = JK.dbl(d, ["airConditioningSetTemperature", "airTemp", "temperature", "vehicleTemperature", "insideTemp"])
            ?? JK.dbl(air, ["temperature"])
        if let rawTemp { state.acTemp = normalizeTemp(rawTemp) }

        state.acWind = JK.int(d, ["frontReqWindLevel"])

        state.totalKm = JK.int(d, ["totalOdometer", "odometer", "totalOdo"])

        if let cs = JK.int(d, ["batteryChargeStatus", "chargeStatus"]) {
            state.chargeStatus = cs
            state.charging = (cs == 1 || cs == 2)
        }

        state.lat = JK.dbl(d, ["lat", "latitude"])
        state.lng = JK.dbl(d, ["lng", "longitude"])
        state.address = JK.str(d, ["address", "addr"])

        state.lastSync = Date()
    }

    /// 温度可能是 25 也可能是 250（×10 定点），大于 40 一律按 ×10 处理
    private func normalizeTemp(_ value: Double) -> Int {
        let v = value > 40 ? value / 10 : value
        return clamp(Int(v.rounded()), 16, 32)
    }

    /// 网关同一账号同时只放行一个请求，链路里每步之间留点间隔，减少撞「排队中」
    private func pause() async {
        await gsleep(0.8)
    }

    private func clamp(_ v: Int, _ low: Int, _ high: Int) -> Int {
        min(max(v, low), high)
    }

    // MARK: - 诊断

    private func step(_ title: String, _ work: () async throws -> [String: Any]) async -> [String: Any]? {
        currentStep = title
        defer { currentStep = nil }
        // 先占位，请求卡住时调试页也能看到卡在哪一步
        stepLog.append("▷ \(title) 请求中…")
        persistTrace()
        do {
            let json = try await work()
            dumps.append(DumpEntry(title: title, text: JK.pretty(json)))
            replaceLine(prefix: "▷ \(title)", with: "\(title) · 成功")
            return json
        } catch {
            let detail = await NetDiag.describe(error)
            failureNotes.append("\(title)→\(String(detail.prefix(60)))")
            replaceLine(prefix: "▷ \(title)", with: "\(title) · 失败：\(detail)")
            if errorText == nil { errorText = "\(title) 失败：\(detail)" }
            return nil
        }
    }

    private func replaceLine(prefix: String, with text: String) {
        if let i = stepLog.lastIndex(where: { $0.hasPrefix(prefix) }) { stepLog[i] = text } else { stepLog.append(text) }
        persistTrace()
    }

    private func log(_ title: String, _ result: String) {
        stepLog.append("\(title) · \(result)")
        persistTrace()
    }

    /// 把当前 trace 落到 UserDefaults，App 被杀/被系统回收后调试页还能看到上次跑到哪
    private func persistTrace() {
        var lines = stepLog
        lines.append("— 车辆 \(cars.first.map { "\($0.plate) \($0.carId)" } ?? "无") · mmsToken \(mmsToken == nil ? "无" : "有") · 落盘 \(Date().formatted(date: .omitted, time: .standard))")
        UserDefaults.standard.set(lines, forKey: "trace_v1")
    }

    private func loadLastTrace() {
        lastRunLog = UserDefaults.standard.stringArray(forKey: "trace_v1") ?? []
    }

    private func resetDiagnostics() {
        currentStep = nil
        stepLog.removeAll()
        dumps.removeAll()
        failureNotes.removeAll()
        mmsToken = nil
    }
}
