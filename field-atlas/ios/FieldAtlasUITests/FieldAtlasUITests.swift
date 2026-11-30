import XCTest

final class FieldAtlasUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        app=XCUIApplication()
        app.launchEnvironment["FIELD_ATLAS_TEST_SESSION"]=UUID().uuidString
        // Automated map panning never consumes the public interactive OSM service.
        app.launchEnvironment["FIELD_ATLAS_TEST_OFFLINE"]="1"
        app.launchArguments=["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
    }
    override func tearDownWithError() throws { app.terminate();XCUIDevice.shared.orientation = .portrait }
    private func capture(_ name:String){let attachment=XCTAttachment(screenshot:XCUIScreen.main.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)}
    private func assertVisibleSurveyLine(map:XCUIElement,midpoint:CGVector,file:StaticString=#filePath,line:UInt=#line){
        let frame=map.frame
        let target=CGRect(x:frame.minX+frame.width*midpoint.dx-12,y:frame.minY+frame.height*midpoint.dy-12,width:24,height:24)
        let visible=NSPredicate{_,_ in
            let image=XCUIScreen.main.screenshot().image
            guard let cg=image.cgImage else{return false}
            let scale=CGFloat(cg.width)/image.size.width
            let rect=CGRect(x:target.minX*scale,y:target.minY*scale,width:target.width*scale,height:target.height*scale)
            guard let crop=cg.cropping(to:rect),let context=CGContext(data:nil,width:crop.width,height:crop.height,bitsPerComponent:8,bytesPerRow:crop.width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),let data=context.data else{return false}
            context.draw(crop,in:CGRect(x:0,y:0,width:CGFloat(crop.width),height:CGFloat(crop.height)))
            let bytes=data.assumingMemoryBound(to:UInt8.self)
            var ink=0
            for i in stride(from:0,to:crop.width*crop.height*4,by:4){
                let r=Double(bytes[i]),g=Double(bytes[i+1]),b=Double(bytes[i+2])
                if g>60 && g>r*1.5 && g>b*1.2 && b<120{ink+=1}
            }
            return ink>=20
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:visible,object:nil)],timeout:10),.completed,"The actual survey stroke must be visible above the basemap at its expected screen location",file:file,line:line)
    }
    private func awaitRotation(landscape:Bool){
        let ready=NSPredicate { _,_ in
            let frame=self.app.windows.firstMatch.frame
            return frame.width>0 && frame.height>0 && (frame.width>frame.height)==landscape
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:12),.completed)
        let action=app.buttons["wizard-next"]
        if action.exists{XCTAssertTrue(app.windows.firstMatch.frame.contains(action.frame),"The complete bottom action must remain inside the window")}
    }
    private func awaitDetailedSurveyRendering(){
        let map=app.otherElements["survey-editor-map"],confirm=app.buttons["survey-confirm"]
        let ready=NSPredicate{_,_ in
            guard map.exists,confirm.exists,confirm.isHittable,!confirm.frame.isEmpty,
                  self.app.windows.firstMatch.frame.contains(confirm.frame) else{return false}
            let frame=map.frame
            guard frame.width>200,frame.height>180 else{return false}
            // Inspect actual map pixels, away from the side buttons and footer.
            // Vertex circles alone on an unloaded grey map must not pass.
            let target=CGRect(x:frame.minX+20,y:frame.minY+20,width:frame.width-100,height:frame.height-70)
            let image=XCUIScreen.main.screenshot().image
            guard let cg=image.cgImage else{return false}
            let scale=CGFloat(cg.width)/image.size.width
            let rect=CGRect(x:target.minX*scale,y:target.minY*scale,width:target.width*scale,height:target.height*scale)
            guard let crop=cg.cropping(to:rect),let context=CGContext(data:nil,width:crop.width,height:crop.height,bitsPerComponent:8,bytesPerRow:crop.width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),let data=context.data else{return false}
            context.draw(crop,in:CGRect(x:0,y:0,width:CGFloat(crop.width),height:CGFloat(crop.height)))
            let bytes=data.assumingMemoryBound(to:UInt8.self)
            var stroke=0,water=0
            for i in stride(from:0,to:crop.width*crop.height*4,by:4){
                let r=Int(bytes[i]),g=Int(bytes[i+1]),b=Int(bytes[i+2])
                if r<50 && g>70 && g<140 && b>40 && b<110{stroke+=1}
                if b>150 && g>140 && b-r>35 && abs(b-g)<50{water+=1}
            }
            return stroke>=80 && water>=200
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:20),.completed,"Wait for the complete editor, the measured green line and real river tiles before accepting the screen")
    }
    private func tap(_ element:XCUIElement,file:StaticString=#filePath,line:UInt=#line){XCTAssertTrue(element.waitForExistence(timeout:12),file:file,line:line);XCTAssertTrue(element.isHittable,file:file,line:line);element.tap()}
    private func revealProject(_ element:XCUIElement){
        let scroll=app.scrollViews["home-scroll"]
        XCTAssertTrue(scroll.exists)
        for _ in 0..<6 {
            if element.exists && element.isHittable { return }
            scroll.swipeUp()
        }
    }
    private func revealList(_ element:XCUIElement){
        let list=app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch:app.scrollViews.firstMatch
        XCTAssertTrue(list.exists,"A visible list is required for scrolling")
        for _ in 0..<14 {
            // SwiftUI can report a cell as hittable below a safe-area toolbar.
            // Scroll until the complete control is inside the list viewport.
            if element.exists && element.isHittable && list.frame.insetBy(dx:0,dy:8).contains(element.frame){return}
            let above=element.exists && !element.frame.isEmpty && element.frame.midY < list.frame.minY+40
            let start=list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:above ? 0.4:0.65))
            let end=list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:above ? 0.65:0.4))
            start.press(forDuration:0.05,thenDragTo:end)
        }
    }
    private func create(_ kind:String,_ title:String){
        let kindButton=app.buttons["project-kind-"+kind];revealProject(kindButton);tap(kindButton);let field=app.textFields["project-title"];tap(field);field.typeText(title);tap(app.buttons["project-create"]);XCTAssertTrue(app.buttons["workspace-add"].waitForExistence(timeout:10))
    }
    func testRegionalMapsAreAvailableBeforeCreatingAProject(){
        tap(app.buttons["home-maps"]);let search=app.searchFields.firstMatch;tap(search);search.typeText("Карелия")
        XCTAssertTrue(app.buttons["map-preview-karelia"].waitForExistence(timeout:10));XCTAssertTrue(app.buttons["map-download-karelia"].exists);capture("regional-map-catalog-karelia")
    }
    func testMapSearchKeepsDownloadVisibleAboveKeyboard(){
        tap(app.buttons["home-maps"])
        let search=app.searchFields.firstMatch;tap(search);search.typeText("Петрозаводск")
        let keyboard=app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout:5))
        let download=app.buttons["map-download-petrozavodsk"],preview=app.buttons["map-preview-petrozavodsk"]
        let reachable=NSPredicate{_,_ in
            [download,preview].allSatisfy{button in
                button.exists && button.isEnabled && button.isHittable && !button.frame.isEmpty &&
                self.app.windows.firstMatch.frame.contains(button.frame) && button.frame.maxY<=keyboard.frame.minY
            }
        }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:reachable,object:nil)],timeout:8),.completed,
                       "The complete map actions must be visible above the keyboard without scrolling past help text")
        capture("map-search-keyboard-actions")
        tap(preview)
        XCTAssertTrue(app.buttons["Открыть эту территорию"].waitForExistence(timeout:8))
        tap(app.buttons["Назад"])
    }
    func testApproximateGPSInPetrozavodskIsShownWithoutSurveyOrigin(){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_LOCATION"]="61.79,34.35,80";app.launch();create("cemetery","Петрозаводск GPS")
        tap(app.buttons["workspace-gps-status"]);XCTAssertTrue(app.staticTexts["gps-status"].waitForExistence(timeout:5));XCTAssertTrue(app.staticTexts["gps-status"].label.contains("80"));capture("approximate-gps-petrozavodsk");tap(app.buttons["Готово"])
    }
    func testRealCityDownloadSurvivesRelaunchAndOpensOffline(){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_OFFLINE"]="0";app.launch()
        tap(app.buttons["home-maps"]);let search=app.searchFields.firstMatch;tap(search);search.typeText("Петрозаводск");tap(app.buttons["map-download-petrozavodsk"])
        let done=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","Доступна без интернета")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout:120));capture("city-map-downloaded")
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_OFFLINE"]="1";app.launch();tap(app.buttons["home-maps"]);tap(app.searchFields.firstMatch);app.searchFields.firstMatch.typeText("Петрозаводск")
        XCTAssertTrue(done.waitForExistence(timeout:20));tap(app.buttons["map-preview-petrozavodsk"])
        XCTAssertTrue(app.staticTexts["Эта карта доступна без интернета"].waitForExistence(timeout:10));capture("petrozavodsk-offline-local-map")
    }
    func testRepeatedGPSPlacementAtSamePositionCompletes(){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_LOCATION"]="61.79,34.35,4";app.launch()
        create("cemetery","Повторное определение места");tap(app.buttons["workspace-add"])
        let gps=app.buttons["observation-gps"]
        for _ in 0..<2{
            tap(gps)
            let ready=NSPredicate(format:"label == %@","Определить место по GPS")
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:gps)],timeout:5),.completed,"A fresh fix at the same coordinate must finish the new request")
        }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@","Место в плане")).firstMatch.exists);capture("same-position-gps-reacquisition")
    }
    func testFourProjectModesAndReturnNavigation(){
        for kind in ["interior","exterior","land","cemetery"]{
            create(kind,"Проверка "+kind);capture("workspace-"+kind);tap(app.buttons["workspace-add"]);XCTAssertTrue(app.textFields["observation-title"].waitForExistence(timeout:10));capture("card-"+kind);tap(app.buttons["Свернуть"]);tap(app.buttons["К проектам"])
        }
    }
    func testProjectSearchAndTypeFilterKeepProjectsSeparate(){
        capture("home-workflows")
        create("cemetery","Учёт захоронений");tap(app.buttons["К проектам"])
        create("land","Дачный участок");tap(app.buttons["К проектам"])
        let search=app.textFields["home-project-search"];revealProject(search);tap(search);search.typeText("Учёт")
        let found=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'home-project-' AND label CONTAINS %@","Учёт захоронений")).firstMatch
        revealProject(found);tap(found);XCTAssertTrue(app.buttons["workspace-boundary"].waitForExistence(timeout:5))
        tap(app.buttons["К проектам"]);revealProject(search)
        tap(app.buttons["Очистить поиск"])
        let menu=app.descendants(matching:.any).matching(identifier:"home-filter-menu").firstMatch
        if menu.exists{
            revealProject(menu);tap(menu)
            // UIKit can retain a non-interactive SwiftUI menu representation with
            // the same identifier. Select the rendered action button, not any node.
            let options=app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@","home-filter-option-land","Участок"))
            let visibleAction:()->XCUIElement? = {
                options.allElementsBoundByIndex.first{button in
                    button.isHittable && !button.frame.isEmpty && self.app.windows.firstMatch.frame.contains(button.frame)
                }
            }
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate{_,_ in visibleAction() != nil},object:nil)],timeout:8),.completed)
            guard let option=visibleAction() else{XCTFail("No visible project filter action: "+options.debugDescription);return}
            tap(option)
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Участок"),object:menu)],timeout:5),.completed)
        }else{
            let filter=app.buttons["home-filter-land"];revealProject(filter);tap(filter)
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Выбран"),object:filter)],timeout:5),.completed)
        }
        let land=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'home-project-' AND label CONTAINS %@","Дачный участок")).firstMatch
        revealProject(land);XCTAssertTrue(land.exists)
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:found)],timeout:5),.completed)
        capture("home-project-filter")
    }
    func testDetailedLocalMapImportsAndKeepsWorkVisibleWithoutServer(){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_MAP"]="petrozavodsk"
        app.launchEnvironment["FIELD_ATLAS_TEST_LOCATION"]="61.78,34.365,4";app.launch()
        create("cemetery","Кладбище · работа без сайта")
        let package=app.buttons["workspace-map-downloads"]
        let ready=NSPredicate(format:"label CONTAINS %@","контрольный фрагмент")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:package)],timeout:15),.completed)
        XCTAssertTrue(app.buttons["workspace-add"].isHittable)
        // SwiftUI exposes Link as a Button on these iOS versions. Verify the
        // actual labelled control and its visible bounds, not a UIKit role.
        let attribution=app.descendants(matching:.any).matching(identifier:"map-attribution").firstMatch
        XCTAssertTrue(attribution.waitForExistence(timeout:5))
        XCTAssertTrue(attribution.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(attribution.frame))
        capture("detailed-offline-map-workspace")
        tap(app.buttons["workspace-boundary"]);tap(app.buttons["track-start-manual"])
        let map=app.otherElements["survey-map"]
        for point in [CGVector(dx:0.35,dy:0.38),CGVector(dx:0.57,dy:0.4),CGVector(dx:0.5,dy:0.57)]{map.coordinate(withNormalizedOffset:point).tap()}
        tap(app.buttons["track-save"]);awaitDetailedSurveyRendering();capture("detailed-offline-map-boundary")
        XCTAssertTrue(app.buttons["survey-close"].exists)
        tap(app.buttons["survey-close"]);tap(app.buttons["workspace-add"])
        XCTAssertTrue(app.textFields["observation-title"].exists);capture("detailed-map-grave-card")
    }
    func testCardSurvivesAllStepsAndRelaunch(){
        create("cemetery","Сохранность карточки");tap(app.buttons["workspace-add"]);let title=app.textFields["observation-title"];tap(title);title.typeText("Плита 18?4")
        for _ in 0..<4{tap(app.buttons["wizard-next"])}
        capture("review-portrait");tap(app.buttons["wizard-next"]);XCTAssertTrue(app.buttons["workspace-objects"].waitForExistence(timeout:10));app.terminate();app.launch()
        let savedProject=app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Сохранность карточки")).firstMatch;revealProject(savedProject);tap(savedProject);tap(app.buttons["workspace-objects"]);tap(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Плита 18?4")).firstMatch);XCTAssertEqual(app.textFields["observation-title"].value as? String,"Плита 18?4");capture("restored-card")
    }
    func testFollowupCardKeepsObjectIdentityAndDoesNotReplacePreviousCard(){
        create("cemetery","Повторное обследование");tap(app.buttons["workspace-add"])
        let identity=app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@","Постоянный ID:")).firstMatch
        XCTAssertTrue(identity.waitForExistence(timeout:5));let original=identity.label
        for _ in 0..<4{tap(app.buttons["wizard-next"])}
        let next=app.buttons["cemetery-new-observation"];revealList(next);tap(next)
        XCTAssertTrue(app.textFields["observation-title"].waitForExistence(timeout:5));XCTAssertTrue(app.textFields["observation-title"].isHittable);XCTAssertEqual(identity.label,original)
        capture("followup-preserves-object-id");tap(app.buttons["Свернуть"]);tap(app.buttons["workspace-objects"])
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Захоронение ·")).count,2)
    }
    func testRotationPreservesEditableCardAndBottomAction(){
        create("land","Поворот экрана");tap(app.buttons["workspace-add"]);let title=app.textFields["observation-title"];tap(title);title.typeText("Длинное название участка")
        XCUIDevice.shared.orientation = .landscapeLeft
        awaitRotation(landscape:true)
        XCTAssertTrue(title.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(title.frame))
        XCTAssertLessThanOrEqual(title.frame.maxY,app.buttons["wizard-next"].frame.minY,"The edited text must remain above the bottom action")
        if app.keyboards.firstMatch.exists {XCTAssertLessThanOrEqual(title.frame.maxY,app.keyboards.firstMatch.frame.minY,"The keyboard must not cover the edited text")}
        XCTAssertTrue(app.buttons["wizard-next"].waitForExistence(timeout:5));XCTAssertTrue(app.buttons["wizard-next"].isHittable);XCTAssertEqual(title.value as? String,"Длинное название участка");capture("card-landscape");tap(app.buttons["wizard-next"])
        XCUIDevice.shared.orientation = .portrait;awaitRotation(landscape:false);XCTAssertTrue(app.buttons["wizard-next"].isHittable);capture("photos-portrait")
    }
    func testWebsiteAccountDoesNotBlockLocalWork(){
        tap(app.buttons["website-account"])
        XCTAssertTrue(app.buttons["website-sign-in"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["website-offline-work"].label.contains("без входа"))
        XCTAssertTrue(app.staticTexts["website-account-status"].exists)
        XCTAssertEqual(app.staticTexts["website-account-status"].label,"Вход нужен для работы с сайтом. Съёмка доступна без интернета.")
        capture("website-account")
        tap(app.buttons["Готово"])
        create("land","Без входа в сайт")
        XCTAssertTrue(app.buttons["workspace-add"].isHittable)
    }
    func testMapScaleControlsAndFit(){
        create("land","Масштаб участка")
        let scale=app.descendants(matching:.any).matching(identifier:"map-scale").firstMatch
        XCTAssertTrue(scale.waitForExistence(timeout:5))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(scale.frame))
        XCTAssertGreaterThan(scale.frame.width,100)
        XCTAssertTrue(scale.label.hasPrefix("Масштаб карты: ≈"))
        let original=scale.label
        let changed=NSPredicate(format:"label != %@",original),restored=NSPredicate(format:"label == %@",original)
        tap(app.buttons["map-zoom-in"])
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:changed,object:scale)],timeout:6),.completed)
        tap(app.buttons["map-fit"])
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:restored,object:scale)],timeout:6),.completed)
        tap(app.buttons["map-zoom-out"])
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:changed,object:scale)],timeout:6),.completed)
        capture("map-scale")
    }
    func testSimulatorDoesNotPretendToHaveLiDAR(){
        create("interior","Проверка оборудования");tap(app.buttons["workspace-scan"]);XCTAssertTrue(app.staticTexts["capture-unavailable"].waitForExistence(timeout:10));XCTAssertFalse(app.buttons["capture-start"].exists);capture("unsupported-lidar");tap(app.buttons["capture-close"]);XCTAssertTrue(app.buttons["workspace-add"].waitForExistence(timeout:5))
    }
    func testFieldAssistantNeedsAccountAndReturnsToWork(){
        create("land","Помощник в поле");tap(app.buttons["workspace-assistant"])
        XCTAssertTrue(app.navigationBars["Помощник x0"].waitForExistence(timeout:10));capture("field-assistant-account")
        let send=app.buttons["field-assistant-send"]
        for _ in 0..<4{if send.isHittable{break};app.swipeUp()}
        XCTAssertTrue(send.exists);XCTAssertFalse(send.isEnabled)
        tap(app.buttons["К работе"]);XCTAssertTrue(app.buttons["workspace-add"].waitForExistence(timeout:5))
    }
    func testTimedFieldTaskPausesAndSavesReport(){
        create("land","Замер задания");tap(app.buttons["workspace-missions"])
        let title=app.textFields["mission-title"];tap(title);title.typeText("Контроль времени")
        tap(app.buttons["mission-mode-timed"])
        XCTAssertTrue(app.buttons["mission-mode-timed"].isSelected)
        let start=app.buttons["mission-start"];if !start.isHittable{app.swipeUp()};tap(start)
        let pause=app.buttons["mission-pause"]
        for _ in 0..<4{if pause.isHittable{break};app.swipeDown()}
        tap(pause);XCTAssertEqual(pause.label,"Продолжить");capture("field-task-paused")
        tap(app.buttons["mission-finish"]);tap(app.buttons["Завершить и сохранить"])
        // SwiftUI exposes LabeledContent as a combined label in the accessibility tree.
        XCTAssertTrue(app.staticTexts["Состояние, Завершено"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Задание завершено. GPX, журнал и карточка результата сохранены."].exists)
        capture("field-task-completed")
        tap(app.buttons["К работе"]);tap(app.buttons["workspace-objects"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Контроль времени")).firstMatch.waitForExistence(timeout:5))
    }
    func testCameraToolsLeaveCenterClearInPortraitAndLandscape(){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_UI_HARNESS"]="camera";app.launch()
        let ids=["capture-close","capture-torch","capture-coverage","capture-help","capture-pause","room-measure","room-photo","room-more","capture-assistant"]
        for orientation in [UIDeviceOrientation.portrait,.landscapeLeft] {
            XCUIDevice.shared.orientation=orientation
            let landscape=orientation == .landscapeLeft
            let ready=NSPredicate{_,_ in let r=self.app.windows.firstMatch.frame;return r.width>0 && (r.width>r.height)==landscape}
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:ready,object:nil)],timeout:12),.completed)
            let window=app.windows.firstMatch.frame
            let clear=CGRect(x:window.midX-window.width*0.25,y:window.minY+16,width:window.width*0.5,height:window.height-32)
            for id in ids{let button=app.buttons[id];XCTAssertTrue(button.waitForExistence(timeout:5));XCTAssertTrue(button.isHittable);XCTAssertTrue(window.contains(button.frame));XCTAssertGreaterThanOrEqual(button.frame.width,44);XCTAssertGreaterThanOrEqual(button.frame.height,44);XCTAssertFalse(clear.intersects(button.frame),id)}
            capture(landscape ? "camera-layout-fixture-landscape":"camera-layout-fixture-portrait")
        }
        tap(app.buttons["capture-torch"]);XCTAssertEqual(app.buttons["capture-torch"].value as? String,"Включено")
        tap(app.buttons["capture-help"]);XCTAssertTrue(app.staticTexts["Это проверка расположения кнопок без камеры и LiDAR."].waitForExistence(timeout:5));tap(app.buttons["К камере"])
        XCTAssertTrue(app.buttons["capture-torch"].isHittable)
    }
    func testCemeteryManualBoundaryRoadAndPathPersist(){
        create("cemetery","Карта кладбища")
        for kind in ["boundary","road","path"] {
            tap(app.buttons["workspace-"+kind]);tap(app.buttons["track-start-manual"])
            let map=app.otherElements["survey-map"].firstMatch
            let points=kind=="boundary" ? [CGVector(dx:0.3,dy:0.34),CGVector(dx:0.7,dy:0.34),CGVector(dx:0.7,dy:0.46),CGVector(dx:0.3,dy:0.46)] : [CGVector(dx:0.4,dy:0.35),CGVector(dx:0.6,dy:0.43)]
            for (index,point) in points.enumerated(){
                map.coordinate(withNormalizedOffset:point).tap()
                let count=app.staticTexts["track-count"]
                let updated=NSPredicate(format:"label == %@","\(index+1) точек")
                XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:updated,object:count)],timeout:5),.completed,"Every map tap must add exactly one vertex")
            }
            XCTAssertEqual(app.staticTexts["track-count"].label,"\(points.count) точек")
            let a=points[points.count-2],b=points[points.count-1]
            assertVisibleSurveyLine(map:map,midpoint:CGVector(dx:(a.dx+b.dx)/2,dy:(a.dy+b.dy)/2))
            capture("manual-"+kind);tap(app.buttons["track-save"])
            XCTAssertTrue(app.buttons["survey-confirm"].waitForExistence(timeout:10));tap(app.buttons["survey-confirm"])
            XCTAssertTrue(app.buttons["workspace-add"].isEnabled)
        }
        tap(app.buttons["workspace-objects"])
        for name in ["Граница 1","Дорога 1","Тропинка 1"]{XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout:5))}
        capture("cemetery-saved-paths")
    }
    private func startSurveyFixture(_ name:String,_ title:String){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_TRACK"]=name;app.launch();create("cemetery",title)
        XCTAssertTrue(app.staticTexts["track-count"].waitForExistence(timeout:10))
    }
    func test263FixWalkNeverBlocksGraveAndCanBeRepairedAfterRelaunch(){
        startSurveyFixture("jitter","Обход 263 точки")
        XCTAssertEqual(app.staticTexts["track-count"].label,"263 точек")
        for id in ["workspace-add","workspace-tools","workspace-scan","workspace-missions","workspace-objects"]{XCTAssertTrue(app.buttons[id].isEnabled)}
        capture("synthetic-263-fixes-controls")
        tap(app.buttons["workspace-add"]);XCTAssertTrue(app.textFields["observation-title"].waitForExistence(timeout:10));tap(app.textFields["observation-title"]);app.textFields["observation-title"].typeText("Могила без готовой границы");tap(app.buttons["Свернуть"])
        app.terminate();app.launch();let project=app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Обход 263 точки")).firstMatch;revealProject(project);tap(project)
        tap(app.buttons["workspace-survey-draft"]);XCTAssertTrue(app.buttons["survey-problem"].waitForExistence(timeout:10));XCTAssertFalse(app.buttons["survey-confirm"].isEnabled)
        let editorMap=app.otherElements["survey-editor-map"].firstMatch
        XCTAssertTrue(editorMap.waitForExistence(timeout:5))
        // The fit padding puts the top edge of this square at 18% (capped
        // at 150pt). Check actual rendered ink, not just saved vertices.
        let topInset=min(150,editorMap.frame.height*0.18)/max(1,editorMap.frame.height)
        assertVisibleSurveyLine(map:editorMap,midpoint:CGVector(dx:0.5,dy:topInset))
        capture("synthetic-263-recovered-editor")
        tap(app.buttons["survey-simplify"]);XCTAssertTrue(app.buttons["survey-apply-simplification"].waitForExistence(timeout:10))
        let proposalMap=app.otherElements["survey-proposal-map"].firstMatch
        XCTAssertTrue(proposalMap.waitForExistence(timeout:5))
        assertVisibleSurveyLine(map:proposalMap,midpoint:CGVector(dx:0.5,dy:min(150,proposalMap.frame.height*0.18)/max(1,proposalMap.frame.height)))
        capture("synthetic-jitter-preview");tap(app.buttons["survey-apply-simplification"])
        let applied=NSPredicate(format:"label == %@","5 точек")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:applied,object:app.staticTexts["survey-point-count"])],timeout:5),.completed)
        XCTAssertFalse(app.buttons["survey-ack-gaps"].exists,"Simplifying an exactly closed GPS walk must not invent a 130m closing gap")
        assertVisibleSurveyLine(map:editorMap,midpoint:CGVector(dx:0.5,dy:min(150,editorMap.frame.height*0.18)/max(1,editorMap.frame.height)))
        capture("synthetic-263-after-simplification")
        XCTAssertTrue(app.buttons["survey-confirm"].isEnabled);tap(app.buttons["survey-confirm"]);tap(app.buttons["workspace-objects"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Могила без готовой границы")).firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Граница 1")).firstMatch.exists);capture("saved-boundary-and-independent-grave")
    }
    func testCrossingCanBeEditedInMiddleWithDeleteUndoInsertAndMove(){
        startSurveyFixture("crossing","Редактор пересечения");tap(app.buttons["track-save"])
        XCTAssertFalse(app.buttons["survey-confirm"].isEnabled);tap(app.buttons["survey-next"])
        tap(app.buttons["survey-delete"]);XCTAssertEqual(app.staticTexts["survey-point-count"].label,"3 точек")
        tap(app.buttons["survey-undo"]);XCTAssertEqual(app.staticTexts["survey-point-count"].label,"4 точек");XCTAssertFalse(app.buttons["survey-confirm"].isEnabled)
        tap(app.buttons["survey-next"]);tap(app.buttons["survey-insert"])
        let map=app.otherElements["survey-editor-map"].firstMatch;map.coordinate(withNormalizedOffset:CGVector(dx:0.30,dy:0.30)).tap()
        let inserted=NSPredicate(format:"label == %@","5 точек")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:inserted,object:app.staticTexts["survey-point-count"])],timeout:5),.completed,"Wait for MapLibre's single-tap recognizer to resolve against double-tap zoom")
        tap(app.buttons["survey-undo"])
        tap(app.buttons["survey-next"]);tap(app.buttons["survey-move"]);map.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.27)).tap()
        let moved=NSPredicate{_,_ in self.app.buttons["survey-undo"].isEnabled}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:moved,object:nil)],timeout:5),.completed)
        XCTAssertEqual(app.staticTexts["survey-point-count"].label,"4 точек");capture("manual-vertex-edit-with-original-preserved")
        tap(app.buttons["survey-close"]);tap(app.buttons["workspace-survey-draft"]);XCTAssertEqual(app.staticTexts["survey-point-count"].label,"4 точек")
    }
    func testNoGPSAndZeroPointsStillAllowSavingAndCreatingGrave(){
        startSurveyFixture("empty","Нет сигнала")
        XCTAssertTrue(app.buttons["track-save"].isEnabled);tap(app.buttons["track-save"])
        XCTAssertEqual(app.staticTexts["survey-point-count"].label,"0 точек");XCTAssertFalse(app.buttons["survey-confirm"].isEnabled)
        capture("no-gps-saved-draft");tap(app.buttons["survey-close"]);tap(app.buttons["workspace-add"])
        XCTAssertTrue(app.textFields["observation-title"].waitForExistence(timeout:10))
    }
    func testGapLineIsSavedAndConnectionsRequireReview(){
        startSurveyFixture("gaps","Разрывы маршрута");capture("synthetic-gps-gap-labelled")
        tap(app.buttons["track-save"]);XCTAssertFalse(app.buttons["survey-confirm"].isEnabled)
        let ack=app.buttons["survey-ack-gaps"];XCTAssertTrue(ack.exists);tap(ack)
        let checked=NSPredicate(format:"value == %@","Проверено")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:checked,object:ack)],timeout:5),.completed)
        XCTAssertTrue(app.buttons["survey-confirm"].isEnabled);capture("gap-line-review");tap(app.buttons["survey-confirm"])
        tap(app.buttons["workspace-objects"]);XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Дорога 1")).firstMatch.exists)
    }
    func testLargeTextSurveyActionsAndLandscapeRemainReachable(){
        app.terminate();app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryXXXL"]
        app.launchEnvironment["FIELD_ATLAS_TEST_TRACK"]="jitter";app.launch();create("cemetery","Крупный текст")
        capture("survey-large-text-before-actions")
        for id in ["track-save","track-pause","track-menu","workspace-add"]{let b=app.buttons[id];XCTAssertTrue(b.isHittable,id);XCTAssertTrue(app.windows.firstMatch.frame.contains(b.frame),id);XCTAssertGreaterThanOrEqual(b.frame.height,44,id)}
        tap(app.buttons["track-menu"]);tap(app.buttons["Убрать последнюю точку"])
        let updated=NSPredicate(format:"label == %@","262 точек")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:updated,object:app.staticTexts["track-count"])],timeout:5),.completed,"Wait for the action-sheet dismissal and refreshed accessibility snapshot; the video confirms the counter changes after the action")
        capture("survey-large-text-portrait");XCUIDevice.shared.orientation = .landscapeLeft;awaitRotation(landscape:true)
        XCTAssertTrue(app.buttons["track-save"].isHittable);XCTAssertTrue(app.buttons["workspace-add"].isHittable);capture("survey-large-text-landscape")
        if app.windows.firstMatch.frame.width<1100{XCTAssertGreaterThan(app.buttons["track-save"].frame.minX,app.windows.firstMatch.frame.midX,"Landscape tools must leave the left side of the map clear")}
        tap(app.buttons["track-save"]);XCTAssertTrue(app.buttons["survey-close"].waitForExistence(timeout:10));XCTAssertTrue(app.buttons["survey-close"].isHittable)
        capture("survey-editor-landscape");tap(app.buttons["survey-close"])
    }
    func testCemeteryMarkersOpenTheirOwnCards(){
        create("cemetery","Метки кладбища")
        for kind in ["entrance","tree","dump","container"] {
            tap(app.buttons["workspace-tools"])
            let feature=app.buttons["marker-"+kind]
            revealList(feature)
            tap(feature)
            app.otherElements["survey-map"].firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.38)).tap()
            XCTAssertTrue(app.textFields["observation-title"].waitForExistence(timeout:8))
            XCTAssertFalse((app.textFields["observation-title"].value as? String ?? "").isEmpty)
            tap(app.buttons["Свернуть"])
        }
        tap(app.buttons["workspace-objects"]);capture("cemetery-markers")
        for title in ["Вход","Дерево","Свалка","Мусорный контейнер"]{XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch.exists)}
    }
    func testMapLayerVisibilityNeverRemovesTheCard(){
        create("cemetery","Проверка слоёв")
        tap(app.buttons["workspace-tools"]);let tree=app.buttons["marker-tree"];revealList(tree);tap(tree)
        app.otherElements["survey-map"].firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.4)).tap()
        tap(app.buttons["Свернуть"]);let marker=app.descendants(matching:.any).matching(identifier:"field-marker-tree").firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout:8))
        capture("map-tree-symbol")
        tap(app.buttons["workspace-map-layers"]);tap(app.buttons["layer-objects"]);XCTAssertEqual(app.buttons["layer-objects"].value as? String,"Скрыт");capture("map-layers-legend");tap(app.buttons["К карте"])
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:marker)],timeout:5),.completed)
        tap(app.buttons["workspace-objects"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Дерево")).firstMatch.exists)
    }
    func testGravePhotoChecklistAndCameraCancelPreserveCard(){
        create("cemetery","Фото захоронения");tap(app.buttons["workspace-add"]);tap(app.buttons["wizard-next"])
        for role in ["overview","inscription","portrait"]{let row=app.buttons["photo-role-"+role];for _ in 0..<4{if row.isHittable{break};app.swipeUp()};XCTAssertTrue(row.isHittable)}
        let overview=app.buttons["photo-role-overview"];for _ in 0..<5{if overview.isHittable{break};app.swipeDown()};tap(overview)
        // The Simulator must report absence of a camera instead of fabricating a photograph.
        let alert=app.alerts["Фотография"];if alert.waitForExistence(timeout:8){tap(alert.buttons["Понятно"])}
        tap(app.buttons["photo-close"]);XCTAssertTrue(app.buttons["photo-role-overview"].waitForExistence(timeout:5));capture("grave-photo-checklist")
        tap(app.buttons["Свернуть"]);tap(app.buttons["workspace-objects"]);XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","0 фото")).firstMatch.exists)
    }
    func testFixturePhotoRetakeAppendPreviewAndSelectForOCR(){
        app.terminate();app.launchEnvironment["FIELD_ATLAS_TEST_PHOTO"]="1";app.launch()
        create("cemetery","Фотографии — тестовый источник");tap(app.buttons["workspace-add"]);tap(app.buttons["wizard-next"])
        tap(app.buttons["photo-role-overview"]);tap(app.buttons["photo-shutter"]);tap(app.buttons["photo-retake"]);tap(app.buttons["photo-shutter"]);capture("photo-review-synthetic-fixture");tap(app.buttons["photo-use"])
        tap(app.buttons["photo-role-overview"]);tap(app.buttons["photo-shutter"]);tap(app.buttons["photo-use"])
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"label == %@","Открыть снимок: Общий вид")).count,2)
        let inscription=app.buttons["photo-role-inscription"];for _ in 0..<5{if inscription.isHittable{break};app.swipeUp()};tap(inscription);tap(app.buttons["photo-shutter"]);tap(app.buttons["photo-use"])
        let preview=app.buttons.matching(NSPredicate(format:"label == %@","Открыть снимок: Плита или табличка")).firstMatch
        for _ in 0..<5{if preview.isHittable{break};app.swipeUp()};tap(preview);capture("inscription-preview-actions");tap(app.buttons["Прочитать этот снимок с x0"])
        XCTAssertTrue(app.navigationBars["Помощник x0"].waitForExistence(timeout:8));XCTAssertTrue(app.staticTexts["x0 · чтение надписи"].exists);capture("ocr-selected-synthetic-photo")
        tap(app.buttons["К работе"]);tap(app.buttons["Свернуть"]);tap(app.buttons["workspace-objects"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@","3 фото")).firstMatch.exists)
    }
    func testSharedTerritoryAvailableWithoutSignIn(){
        create("cemetery","Общая карта")
        tap(app.buttons["workspace-territory"])
        XCTAssertTrue(app.staticTexts["territory-status"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["territory-status"].label.contains("без интернета"))
        let search=app.searchFields.firstMatch;tap(search);search.typeText("Первая ГЭС")
        let place=app.buttons.matching(NSPredicate(format:"label CONTAINS %@","Первая ГЭС")).firstMatch
        revealList(place);tap(place)
        XCTAssertTrue(app.buttons["workspace-territory"].waitForExistence(timeout:8))
        capture("shared-territory-offline")
    }
}
