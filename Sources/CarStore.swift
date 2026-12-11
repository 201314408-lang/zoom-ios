import Foundation
import Combine

@MainActor
final class CarStore: ObservableObject {
    @Published var state = CarState()
    @Published var cars: [CarSummary] = []
    @Published var isLoading = false
    @Published var errorText: String?

    /// 拉车辆列表（/app-third/api/user/cars）
    func loadCars() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }

        do {
            let json = try await APIClient.shared.get("/app-third/api/user/cars")
            let list = Self.findCarArray(in: json)
            cars = list.compactMap { CarSummary(json: $0) }
            if cars.isEmpty {
                errorText = "没有返回车辆数据"
            }
        } catch {
            errorText = await NetDiag.describe(error)
        }
    }

    /// 拉车辆状态（/app-third/api/car/data）
    func refreshState() async {
        guard let vin = cars.first?.vin else { return }
        do {
            let json = try await APIClient.shared.get(
                "/app-third/api/car/data",
                query: ["vin": vin, "isNev": "0"]
            )
            applyState(json)
        } catch {
            errorText = await NetDiag.describe(error)
        }
    }

    private func applyState(_ json: [String: Any]) {
        let data = APIClient.payload(json)

        func int(_ keys: [String]) -> Int? {
            for key in keys {
                if let v = data[key] as? Int { return v }
                if let v = data[key] as? Double { return Int(v) }
                if let v = data[key] as? String, let n = Int(v) { return n }
            }
            return nil
        }

        if let soc = int(["soc", "batterySoc", "elecPercent"]) { state.soc = soc }
        if let range = int(["range", "evRange", "endurance"]) { state.rangeKm = range }
        if let total = int(["totalMileage", "mileage", "odometer"]) { state.totalKm = total }
        if let lock = data["locked"] as? Bool { state.locked = lock }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        state.lastSync = formatter.string(from: Date())
    }

    /// 递归找出响应里第一个「数组里的字典含 vin」的结构
    private static func findCarArray(in json: [String: Any]) -> [[String: Any]] {
        for value in json.values {
            if let list = value as? [[String: Any]],
               list.contains(where: { $0["vin"] != nil || $0["VIN"] != nil }) {
                return list
            }
            if let dict = value as? [String: Any] {
                let found = findCarArray(in: dict)
                if !found.isEmpty { return found }
            }
        }
        return []
    }
}
