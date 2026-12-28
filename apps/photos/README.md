# Diskmap

Приложение для iPhone с iOS 18 и новее. Для сборки нужен Xcode с iOS 27 SDK.
Команды выполняются из корня lua-objc и только собирают приложение.

```sh
make ipad APP=photos
make ipad-simulator APP=photos
```

Идентификатор сборки по умолчанию — `org.luaobjc.diskmap`. Установка такой
сборки поверх исходного Diskmap заменит его. Для одновременной проверки двух
версий на симуляторе укажите отдельный идентификатор и имя пакета.

```sh
make ipad-simulator APP=photos BUNDLE_ID=org.luaobjc.diskmap.portcheck APP_BUNDLE=PortCheck
```

У каждой установки свои разрешения и кэш. Медиатека у них общая.
Подготовка копий создаёт временные файлы. Сохранение копий и удаление
оригиналов — отдельные операции с медиатекой.

## Как выбрать файлы

Кнопка «Сжать фото и видео» открывает выбор по размеру. Фильтры «Фото» и
«Видео» сохраняют общий выбор. Для одного файла открывается сравнение, для
нескольких — настройка качества копий. Блок «Самые крупные» показывает до
трёх файлов с известным размером вне избранного.

Экономия считается по размеру подготовленных копий и соответствующих
оригиналов. При оптимизации хранилища iCloud на устройстве может
освободиться меньше места. Кнопка «Остановить» отменяет подготовку и
очищает временные файлы. Если результат сохранения нельзя проверить,
повторная запись и удаление оригиналов для этого набора недоступны.

## Устройство приложения

- `Controller.lua` и `controllers/` управляют навигацией, доступом, выбором
  файлов и обработкой копий. Разметка экранов находится в `views/`.
- `models/Library.lua` задаёт группы, пороги и сортировку.
  `models/Compression.lua` определяет состояния сравнения и экспорта.
- [Модуль Photos](../../src/plugins/photos) подключается при сборке
  `APP=photos`. Он работает с PhotoKit, Vision, ImageIO и AVFoundation.
  В универсальном хосте для потоковой разработки этот модуль отсутствует.
- Тексты интерфейса и разрешений находятся в `Localizable.xcstrings`
  и `InfoPlist.xcstrings`. Сборка компилирует их в ресурсы приложения.

## Анимация в UIKit

В [ScanArtwork.etlua](views/ScanArtwork.etlua) каждый снимок лежит в своём
`AnimatedLayer`. Этот контейнер размещает элементы как `ZStack`. Он повторяет
движение средствами Core Animation, пока `running` включён и слой находится
в активном окне. При выключении `running` параметр `settleDuration` задаёт
время возврата. Системное «Уменьшение движения» отключает повторение.

```xml
<AnimatedLayer property="translationY" fromValue="0" toValue="-4"
    duration="2.15" autoreverses="true" running="<%= scanning %>" settleDuration="0.32">
    <Image asset="ScanArtwork" width="65" height="54" />
</AnimatedLayer>
```

Доступны `translationX` и `translationY` в пунктах, `rotation` в радианах,
`scale` и `opacity`. Для разового появления вызовите
`ns.animateLayer(refs.scanCheck, "scale", {fromValue = 0.5, duration = 0.48, damping = 0.72})`
после монтажа представления. В [Dashboard.lua](controllers/Dashboard.lua)
также показаны переход `ns.crossDissolve` и обновление счётчиков размера
через `ns.animateByteCount`. Lua получает только новые результаты сканирования.

## Тесты без медиатеки

```sh
make test TEST_FILES="tests/photos_library.test.lua tests/photos_flow.test.lua tests/photos_compression.test.lua tests/uikit_animation.headless.test.lua"
```
