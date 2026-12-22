import Foundation

// 검사용 빈 자리: 검사하는 앱 파일(SpaceModel.swift)이 저장할 때 부르는 '바깥으로 내보내기'들.
// 검사에선 아무것도 하지 않음 (iCloud·앱 그룹 폴더·탐험 가구 파일). 진짜는 CloudBackup.swift, ShareExport.swift, Voxels.swift
enum CloudBackup {
    static func push(_ s: SpaceData) {}
    static func remove(_ id: String) {}
}
enum ShareExport {
    static func schedule(_ id: String) {}
    static func remove(_ id: String) {}
}
enum VoxStore {
    static func clear(_ id: String) {}
}
enum FurnStore {
    static func clear(_ id: String) {}
}
