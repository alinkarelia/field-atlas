import SwiftUI
import FieldCore

struct FieldMapLayers:Equatable {
    var boundaries=true
    var paths=true
    var objects=true
    var places=true
    var allVisible:Bool{boundaries && paths && objects && places}
    func includes(_ record:Observation)->Bool {
        switch record.kind{case "boundary":return boundaries;case "road","path":return paths;default:return objects}
    }
}

struct MapLayersView:View {
    @Binding var layers:FieldMapLayers
    @EnvironmentObject var maps:MapPackageStore
    @Environment(\.dismiss) private var dismiss
    let records:[Observation]
    var body:some View {
        NavigationStack{Form{
            Section("Показывать на карте"){
                layer("Границы · \(records.filter{$0.kind=="boundary"}.count)","point.topleft.down.curvedto.point.bottomright.up",$layers.boundaries,"layer-boundaries")
                layer("Дороги и тропинки · \(records.filter{["road","path"].contains($0.kind)}.count)","road.lanes",$layers.paths,"layer-paths")
                layer("Карточки и метки · \(records.filter{!$0.isSurvey}.count)","mappin.and.ellipse",$layers.objects,"layer-objects")
                layer("Места и памятники из каталога","building.columns",$layers.places,"layer-places")
                if !layers.allVisible{Button("Показать все слои"){layers=FieldMapLayers()}}
                Text("Все записи доступны в «Списке». Текущий записываемый обход всегда виден, независимо от выбора слоёв.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Обозначения"){
                legend("Подтверждённая граница",Palette.green)
                legend("Дорога",Palette.blue)
                legend("Тропинка",Color(red:0.5,green:0.3,blue:0.12))
                legend("Черновик — можно исправить",.orange)
                legend("Пересечение в редакторе",.red)
                Label("Разрыв GPS — промежуток без измерений",systemImage:"exclamationmark.triangle").font(.subheadline)
                ForEach([SurveyFeature.entrance,.tree,.dump,.container]){feature in Label(feature.title,systemImage:feature.symbol).font(.subheadline)}
            }
            Section("Подложка"){MapAvailabilityView(maps:maps);MapAttribution()}
        }.navigationTitle("Слои карты").navigationBarTitleDisplayMode(.inline).toolbar{Button("К карте"){dismiss()}}}
    }
    private func legend(_ title:String,_ color:Color)->some View {
        HStack(spacing:12){Capsule().fill(color).frame(width:28,height:4);Text(title).font(.subheadline)}
    }
    private func layer(_ title:String,_ symbol:String,_ visible:Binding<Bool>,_ id:String)->some View {
        Button{visible.wrappedValue.toggle()}label:{HStack{Label(title,systemImage:symbol).foregroundStyle(Palette.ink);Spacer();Image(systemName:visible.wrappedValue ? "checkmark.circle.fill":"circle").foregroundStyle(Palette.green)}.frame(minHeight:44).contentShape(Rectangle())}.buttonStyle(.plain).accessibilityIdentifier(id).accessibilityValue(visible.wrappedValue ? "Показан":"Скрыт")
    }
}
