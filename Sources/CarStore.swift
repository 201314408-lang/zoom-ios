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

    struct DumpEntry: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    /// 车控票（/api-auth/oauth/user/mmsToken 下发），car/data 与车控接口都要带
    private(set) var mmsToken: String?
    private var autoTask: Task<Void, Never>?

    // MARK: - 完整链路

    /// 登录后跑一遍：当前用户（含车辆）→ 车控票 → 车详拿 carId → 车况
    /// 原版的 user/cars 接口经常回「排队中」，这里不再强依赖它
    func bootstrap() async {
        isLoading = true
        errorText = nil
        resetDiagnostics()
        defer { isLoading = false }

        // 1. 当前用户：data.vehicleUserRelations 里就有 vin / 车牌 / 车系
        guard let user = await step("current/user", { try await APIClient.shared.get("/api-auth/oauth/current/user") }) else {
            errorText = errorText ?? "用户信息获取失败"
            return
        }

        let relations = JK.listWithVin(in: user)
        let picked = relations.first { ($0["isDefault"] as? Bool) == true } ?? relations.first
        guard let picked, let vin = JK.str(picked, ["vin"]) else {
            errorText = "账号下没找到车辆"
            return
        }
        if let car = CarSummary(json: picked) { cars = [car] }
        log("车辆", JK.str(picked, ["licensePlateNumber", "plate", "series"]) ?? vin)

        await pause()

        // 2. 车控票：body 只有 {vin}
        var ticket = APIClient.shared.token ?? ""
        if let resp = await step("mmsToken", { try await APIClient.shared.post("/api-auth/oauth/user/mmsToken", body: ["vin": vin]) }) {
            if let t = JK.str(JK.payload(resp), ["access_token", "accessToken", "token"]) {
                mmsToken = t
                ticket = t
                log("车控票", "已获取")
            } else {
                log("车控票", "未返回，沿用登录 token")
            }
        }

        await pause()

        // 3. 车详：拿 carId（表单 token/vin/type=5）
        if let detail = await step("detail-by-vin", {
            try await APIClient.shared.postForm(
                "/app-third/api/v2/car/get-detail-by-vin",
                fields: ["token": ticket, "vin": vin, "type": "5"]
            )
        }) {
            let d = JK.payload(detail)
            if let carId = JK.str(d, ["carId"]), var car = cars.first {
                car.carId = carId
                cars = [car]
                log("carId", carId)
            }
        }

        // 3b. 车详没给 carId 时，退回 user/cars 再试一次
        if cars.first?.carId.isEmpty != false {
            await pause()
            if let listJSON = await step("user/cars", {
                try await APIClient.shared.postForm("/app-third/api/user/cars", fields: ["token": ticket, "type": "0"])
            }) {
                let dicts = JK.carDicts(in: listJSON)
                let parsed = dicts.compactMap { CarSummary(json: $0) }
                if !parsed.isEmpty {
                    cars = parsed
                    log("车辆列表", "\(parsed.count) 台")
                }
            }
        }

        // 4. 车况
        await refreshState()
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
            let json = try await APIClient.shared.get(
                "/app-third/api/car/data",
                query: [
                    "carId": car.carId,
                    "token": ticket,
                    "keys": "*",
                    "isNev": "0"
                ]
            )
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
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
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

        // 空调：airStatus 在顶层或 air.status 里
        let airStatus = JK.int(d, ["airStatus"]) ?? JK.int(air, ["status"])
        if let airStatus { state.acOn = (airStatus == 1) }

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
        try? await Task.sleep(nanoseconds: 800_000_000)
    }

    private func clamp(_ v: Int, _ low: Int, _ high: Int) -> Int {
        min(max(v, low), high)
    }

    // MARK: - 诊断

    private func step(_ title: String, _ work: () async throws -> [String: Any]) async -> [String: Any]? {
        currentStep = title
        defer { currentStep = nil }
        do {
            let json = try await work()
            dumps.append(DumpEntry(title: title, text: JK.pretty(json)))
            log(title, "成功")
            return json
        } catch {
            let detail = await NetDiag.describe(error)
            log(title, "失败：\(detail)")
            if errorText == nil { errorText = "\(title) 失败：\(detail)" }
            return nil
        }
    }

    private func log(_ title: String, _ result: String) {
        stepLog.append("\(title) · \(result)")
    }

    private func resetDiagnostics() {
        currentStep = nil
        stepLog.removeAll()
        dumps.removeAll()
        mmsToken = nil
    }
}
