import SwiftUI
import FieldCore

enum BasemapMode:Equatable {
    case archiveOnline,communityOnline,downloaded,overview
    var symbol:String {switch self {
    case .archiveOnline,.communityOnline:return "network"
    case .downloaded:return "checkmark.circle.fill"
    case .overview:return "exclamationmark.triangle"
    }}
    var caption:String {switch self {
    case .archiveOnline:return "Подробная карта · онлайн"
    case .communityOnline:return "OpenStreetMap · онлайн"
    case .downloaded:return "Карта сохранена на устройстве"
    case .overview:return "Только обзор · скачайте подробную карту"
    }}
    var detail:String {switch self {
    case .archiveOnline:return "Подложка загружается с сервера атласа. Ваши объекты и обходы сохраняются на устройстве."
    case .communityOnline:return "Сервер атласа недоступен. Подложка загружается напрямую с OpenStreetMap; ваши карточки и записи остаются в проекте. Для работы без сети скачайте пакет региона."
    case .downloaded:return "Для этой территории используется проверенный файл карты. Интернет для её просмотра не нужен."
    case .overview:return "Здесь нет скачанной подробной карты. Обзор мира не содержит всех улиц и зданий. Можно сохранять обходы и карточки, скачать регион или открыть его файл через «Файлы»."
    }}
}

struct MapAvailabilityView:View {
    @ObservedObject var maps:MapPackageStore
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            Label(maps.mode.caption,systemImage:maps.mode.symbol).font(.headline)
                .foregroundStyle(maps.mode == .overview ? Palette.warning:Palette.green)
                .accessibilityIdentifier("map-availability")
            Text(maps.mode.detail).font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

/// The same compact, legible attribution is used above the working panels,
/// including while recording and in landscape; it never covers map gestures.
struct MapAttribution:View {
    var body:some View {
        Link("© OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
            .font(.system(size:10)).foregroundStyle(Palette.ink)
            .padding(.horizontal,7).padding(.vertical,3)
            .background(.white.opacity(0.94),in:Capsule())
            .accessibilityIdentifier("map-attribution")
    }
}

/// The segment has the same 100-point width used for the map's ground distance.
struct MapScaleBar:View {
    let label:String
    var body:some View {
        VStack(spacing:2){
            Text(label).font(.system(size:10)).lineLimit(1)
            HStack(spacing:0){Rectangle().frame(width:1,height:6);Rectangle().frame(height:1);Rectangle().frame(width:1,height:6)}.frame(width:100)
        }.foregroundStyle(Palette.ink).padding(.horizontal,7).padding(.vertical,4)
            .background(.white.opacity(0.92),in:RoundedRectangle(cornerRadius:6))
            .accessibilityElement(children:.ignore).accessibilityLabel("Масштаб карты: "+label)
            .accessibilityIdentifier("map-scale")
    }
}
