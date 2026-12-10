// 화면 글자: 열쇠가 곧 영어 문장. 번역은 lang/<언어>.lproj/Localizable.strings (build.sh가 앱에 넣는다).
// 시스템 언어를 따르고, 번역이 없는 언어는 영어로 나온다.
import Foundation

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
// 메뉴용: 시스템 언어와 상관없이 영문. 한국어로 적힌 연결 시험 이름을 영문으로 바꿀 때 쓴다.
private let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap { Bundle(path: $0) }
func EN(_ key: String) -> String { english?.localizedString(forKey: key, value: key, table: nil) ?? key }
func L(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: ""), arguments: args) }
