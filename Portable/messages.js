// Player-facing copy. Each stable key pairs English and Russian; game identifiers stay language-neutral.
import { tableMessages } from './table-messages.js';
export const messages = Object.freeze({
  ...tableMessages,
  'clan.cedar': ['Cedar', 'Кедр'],
  'clan.willow': ['Willow', 'Ива'],
  'clan.larch': ['Larch', 'Лиственница'],
  'clan.juniper': ['Juniper', 'Можжевельник'],
  'clan.alder': ['Alder', 'Ольха'],
  'role.gatherer': ['Gatherer', 'Собиратель'],
  'role.hunter': ['Hunter', 'Охотник'],
  'role.fisher': ['Fisher', 'Рыбак'],
  'role.hut': ['Hut', 'Хижина'],
  'role.recall': ['Recall a figure', 'Вернуть фигуру'],
  'role.pass': ['Leave tile empty', 'Без фигуры'],
  'terrain.forest': ['Forest', 'Лес'],
  'terrain.river': ['River', 'Река'],
  'score.trap': ['Trap', 'Ловушка'],
  'special.logboat': ['Logboat', 'Лодка'],
  'score.water': ['Water system', 'Водная система'],
  'score.hunt': ['Hunting', 'Охота'],
  'score.camp': ['Winter camp', 'Зимовье'],
  'error.preferences': [
    'This device could not save your settings.',
    'Устройство не разрешило сохранить настройки.'
  ],
  'error.code': [
    'Enter the six-character room code using letters and digits.',
    'Нужен код из шести латинских букв или цифр.'
  ],
  'error.notFound': [
    'Room not found. Check the code and server address.',
    'Комната не найдена. Проверьте код и адрес сервера.'
  ],
  'error.full': [
    'This room is full or the game has already started.',
    'Комната заполнена или партия уже началась.'
  ],
  'error.name': ['Check your clan name.', 'Проверьте название клана.'],
  'error.endpoint': [
    'Check the game server’s HTTPS address.',
    'Проверьте HTTPS-адрес игрового сервера.'
  ],
  'error.busy': [
    'The server is confirming your previous move.',
    'Сервер подтверждает предыдущий ход.'
  ],
  'error.turn': ['Another clan is taking its turn.', 'Сейчас ход другого клана.'],
  'error.changed': [
    'The room has changed. Wait for the board to sync.',
    'Состояние комнаты изменилось. Дождитесь синхронизации.'
  ],
  'error.connection': [
    'The game server is unavailable. Check your connection and the server address in room setup.',
    'Нет связи с игровым сервером. Проверьте подключение и адрес в настройках комнаты.'
  ],
  'save.finished': ['Game results', 'Итоги партии'],
  'save.resume': ['Resume game', 'Продолжить партию'],
  'action.open': ['Open', 'Открыть'],
  'save.delete': ['Delete save', 'Удалить сохранение'],
  'room.name': ['Room', 'Комната'],
  'room.online': ['Online', 'В сети'],
  'room.last': ['Last known state', 'Последнее состояние'],
  'data.title': ['Game data', 'Данные игры'],
  'action.retry': ['Try again', 'Попробовать ещё раз'],
  'data.loading': ['Loading the tile set…', 'Загружаем набор тайлов…'],
  'error.save': [
    'This game is running in memory. Your browser could not save it to this device.',
    'Партия открыта в памяти. Браузер не разрешил записать сохранение.'
  ],
  'error.size': [
    'The saved game exceeds the size limit.',
    'Сохранение превышает допустимый размер.'
  ],
  'error.deck': ['This deck is unavailable.', 'Колода недоступна.'],
  'error.names': ['Give each clan a name.', 'Укажите название для каждого клана.'],
  'error.install': [
    'The deck is unavailable. Check that the game is fully installed.',
    'Колода недоступна. Проверьте установку игры.'
  ],
  'error.clan': ['Enter your clan name.', 'Введите название вашего клана.'],
  'tile.start': ['Starting tile', 'Начальный тайл'],
  'tile.menhir': ['Menhir tile', 'Менгирный тайл'],
  'tile.land': ['Land tile', 'Тайл местности'],
  'terrain.meadow': ['Meadow', 'Луг'],
  'terrain.arm': ['River segment', 'Рукав реки'],
  'terrain.lake': ['Lake', 'Озеро'],
  'animal.mammoth': ['mammoth', 'мамонт'],
  'animal.deer': ['deer', 'олень'],
  'animal.aurochs': ['aurochs', 'тур'],
  'animal.tiger': ['tiger', 'тигр'],
  'special.pit': ['Pit trap', 'Волчья яма'],
  'special.trap': ['Hunting trap', 'Охотничья ловушка'],
  'special.fire': ['Wildfire', 'Огонь'],
  'special.raft': ['Raft', 'Плот'],
  'special.shaman': ['Shaman', 'Шаман'],
  'asset.fish': ['fish ×', 'рыба ×'],
  'asset.mushrooms': ['mushrooms ×', 'грибы ×'],
  'asset.menhir': ['menhir', 'менгир'],
  'board.square': ['Square', 'Клетка'],
  'board.access': [
    'Game board. Arrows select a square. R rotates right, Shift+R rotates left, and Enter confirms. End centers the active tile.',
    'Поле. Стрелки выбирают клетку. R поворачивает вправо, Shift+R влево, Enter подтверждает. End показывает активный тайл.'
  ],
  'board.chooseRole': [
    'Game board. Use the arrow keys to select a role or pass, and Enter to confirm.',
    'Поле. Стрелками выберите роль или пропуск, затем нажмите Enter для подтверждения.'
  ],
  'board.browse': [
    'Game board. Use plus or minus to zoom and Home to fit the board.',
    'Поле. Плюс и минус меняют масштаб. Клавиша Home показывает всё поле.'
  ],
  'board.clans': ['Clans', 'Кланы'],
  'action.guide': ['Guide', 'Справочник'],
  'action.menu': ['Game menu', 'Меню партии'],
  'board.zoomOut': ['Zoom out', 'Уменьшить'],
  'board.zoomIn': ['Zoom in', 'Увеличить'],
  'board.fit': ['Fit board', 'Всё поле'],
  'board.page': ['· Game table', '· Игровой стол'],
  'board.local': ['Pass and play', 'Партия за одним экраном'],
  'room.disconnected': [
    'Offline. Showing the last confirmed board. You can play again after reconnecting.',
    'Офлайн. Показано последнее подтверждённое поле. Ходы будут доступны после подключения.'
  ],
  'turn.yours': ['Your turn', 'Ваш ход'],
  'turn.results': ['Results', 'Итоги'],
  'turn.clan': ['Clan turn', 'Ход клана'],
  'end.rank': ['Rank', 'Место'],
  'end.clan': ['Clan', 'Клан'],
  'end.points': ['Points', 'Очки'],
  'end.award': ['Award', 'Награда'],
  'end.lastAwards': ['Last-turn awards', 'Очки за последний ход'],
  'end.valley': ['The valley is complete', 'Долина собрана'],
  'end.tie': ['Tie', 'Ничья'],
  'end.win': ['Victory', 'Победа'],
  'end.scores': [
    'The table shows each clan’s final score.',
    'Финальные очки всех кланов — в таблице.'
  ],
  'action.camp': ['To camp', 'В лагерь'],
  'room.wait': ['Waiting to reconnect to the room.', 'Ожидаем подключения к комнате.'],
  'turn.wait': [
    'Another clan is playing. You can explore the board.',
    'Сейчас действует другой игрок. Поле можно осматривать.'
  ],
  'tile.left': ['Rotate 90° left', 'Повернуть влево на 90°'],
  'tile.right': ['Rotate 90° right', 'Повернуть вправо на 90°'],
  'tile.return': ['Return tile to hand', 'Вернуть тайл в руку'],
  'tile.roles': ['Roles', 'Роли'],
  'tile.pass': ['Pass', 'Пропуск'],
  'tile.done': ['Confirm', 'Готово'],
  'tile.fits': ['The edges match.', 'Стороны совпадают.'],
  'tile.neverFits': ['This tile cannot fit here. Try another square.', 'Этот тайл не подходит сюда. Выберите другую клетку.'],
  'tile.spokenSite': ['site {index} of {total}', 'участок {index} из {total}'],
  'tile.position': ['Selected square', 'Выбранная клетка'],
  'tile.showActive': ['Show active tile', 'Показать активный тайл'],
  'tile.dragHint': ['Drag the tile or choose an adjacent square. Rotate to match the edges, then confirm by the tile.', 'Перетащите тайл или выберите соседнюю клетку. Совместите стороны и подтвердите ход рядом с тайлом.'],
  'tile.inspect': ['Inspect the tile in hand', 'Подробности тайла в руке'],
  'turn.remaining': ['Left in the deck:', 'Осталось в колоде:'],
  'turn.placeHint': [
    'Choose an empty space marked with a plus. Rivers, forests and meadows must match every neighboring edge.',
    'Нажмите свободную клетку с плюсом. Реки, лес и луг должны совпасть со всеми соседями.'
  ],
  'action.rotate': ['Rotate', 'Повернуть'],
  'action.step': ['Next space', 'Другая клетка'],
  'board.selected': ['Selected space', 'Выбрана клетка'],
  'turn.mismatch': [
    'The edges do not match. Rotate the tile.',
    'Стороны не совпадают. Поверните тайл.'
  ],
  'action.place': ['Place tile', 'Положить тайл'],
  'turn.figures': ['Figures left:', 'Свободно фигур:'],
  'turn.huts': ['· Huts:', '· Хижин:'],
  'turn.actionHint': [
    'Choose a feature or leave the tile empty.',
    'Выберите участок или оставьте тайл пустым.'
  ],
  'action.confirm': ['Confirm choice', 'Подтвердить действие'],
  'phase.final': ['Final board', 'Итоговое поле'],
  'phase.action': ['Choose an action', 'Выбор действия'],
  'phase.place': ['Tile placement', 'Размещение тайла'],
  'notice.saveChanged': [
    'The saved game changed in another tab. The latest stored state is now shown.',
    'Сохранение изменилось в другой вкладке. Показано его текущее состояние.'
  ],
  'notice.tab': ['A move from another tab has been applied.', 'Учтён ход из другой вкладки.'],
  'error.move': [
    'That move is unavailable. Choose a different feature.',
    'Этот ход недоступен. Выберите другой участок.'
  ],
  'board.room': ['· Room', '· Комната'],
  'board.saved': ['· Saved on this device', '· Сохранение на устройстве'],
  'action.continue': ['Continue', 'Продолжить'],
  'action.settings': ['Settings', 'Настройки'],
  'room.share': ['Share room', 'Поделиться комнатой'],
  'action.home': ['Return to camp', 'Вернуться в лагерь'],
  'room.leave': ['Leave room', 'Покинуть комнату'],
  'room.forget': ['Forget finished room', 'Забыть завершённую комнату'],
  'room.advanced': ['Room recovery', 'Восстановление комнаты'],
  'room.forgetDevice': ['Forget room on this device', 'Забыть комнату на этом устройстве'],
  'room.confirmForget': ['Forget this room on this device?', 'Забыть комнату на этом устройстве?'],
  'room.forgetActive': [
    'This permanently removes the key to this seat from this device. The remote score stays the same. You cannot rejoin the same seat as a new player, and the other clans may be unable to finish. Your local match is kept.',
    'С устройства будет удалён ключ от этого места. Счёт на сервере сохранится. Занять то же место заново нельзя, поэтому остальные кланы могут потерять возможность закончить партию. Местная партия сохранится.'
  ],
  'room.seatLost': [
    'The server no longer recognizes this seat. The last confirmed state is available on this device.',
    'Сервер больше не признаёт это место. На устройстве доступно последнее подтверждённое состояние.'
  ],
  'room.gone': [
    'This room no longer exists on the server. Its last confirmed state is available on this device.',
    'Этой комнаты больше нет на сервере. На устройстве доступно последнее подтверждённое состояние.'
  ],
  'room.leaveOffline': [
    'Reconnect to the room before leaving. Your seat has been kept.',
    'Для выхода нужно восстановить связь с комнатой. Ваше место сохранено.'
  ],
  'room.noStorage': [
    'Online play needs browser storage to recover your seat. You can still play a local match on one device.',
    'Для сетевой партии нужно хранилище браузера, чтобы сохранить доступ к вашему месту. Игра на одном устройстве доступна.'
  ],
  'room.restoredCheckpoint': [
    'The server restored an earlier room save. The board now shows that confirmed state.',
    'Сервер восстановил более раннее сохранение комнаты. Показано подтверждённое поле.'
  ],
  'room.memory': [
    'Keep this window open. The seat is only in memory and cannot be restored after closing.',
    'Оставьте это окно открытым. Место хранится только в памяти, после закрытия его не восстановить.'
  ],
  'room.checkpoint': [
    'Your seat is saved. The offline copy of the board is older than the current match.',
    'Ваше место сохранено. Офлайн-копия поля отстаёт от текущего состояния партии.'
  ],
  'room.forgetBody': [
    'This removes the finished room from this device.',
    'Завершённая комната будет удалена с этого устройства.'
  ],
  'room.code': ['Room code', 'Код комнаты'],
  'notice.code': ['Code copied', 'Код скопирован'],
  'notice.link': ['Link copied', 'Ссылка скопирована'],
  'room.invite': ['Invitation', 'Приглашение'],
  'room.sendCode': ['Send your friends this room code', 'Передайте друзьям код комнаты'],
  'room.link': ['Link', 'Ссылка'],
  'confirm.delete': ['Delete saved game?', 'Удалить сохранение?'],
  'confirm.deleteBody': [
    'This removes the local game from this device.',
    'Это удалит местную партию с устройства.'
  ],
  'action.delete': ['Delete', 'Удалить'],
  'error.delete': ['The saved game could not be deleted.', 'Не удалось удалить сохранение.'],
  'tile.hand': ['Tile in hand', 'Тайл в руке'],
  'confirm.leave': ['Leave the room?', 'Покинуть комнату?'],
  'confirm.leaveBody': [
    'After a game starts, leaving discards this device’s seat. Return to camp to keep your place.',
    'После начала партии это устройство потеряет доступ к своему месту. Чтобы сохранить доступ, вернитесь в лагерь.'
  ],
  'action.leave': ['Leave', 'Покинуть'],
  'confirm.new': ['Start over?', 'Начать заново?'],
  'confirm.newBody': [
    'The new game will replace your local saved game.',
    'Существующая местная партия будет заменена новой.'
  ],
  'action.new': ['Start a new game', 'Начать новую партию'],
  'error.tab': [
    'The updated save could not be read.',
    'Не удалось прочитать обновлённое сохранение.'
  ],
  'error.record': [
    'The save is damaged or incompatible with this version.',
    'Сохранение несовместимо или повреждено.'
  ],
  'error.roomRestore': [
    'Access to your online room could not be restored.',
    'Не удалось восстановить доступ к сетевой комнате.'
  ],
  'error.firstRun': [
    'The tile set could not be loaded. Open the game while connected to prepare it for offline play.',
    'Не удалось загрузить набор тайлов. Откройте игру при подключении к сети, чтобы подготовить первый офлайн-запуск.'
  ],
  'action.close': ['Close', 'Закрыть'],
  'guide.title': ['Field guide', 'Полевой справочник'],
  'guide.intro': [
    'Build the valley one turn at a time. The clan with the most points at the end wins.',
    'Долина складывается ход за ходом. Побеждает клан, который наберёт больше очков к концу партии.'
  ],
  'guide.join': ['Match the landscape.', 'Соедините ландшафт.'],
  'guide.joinBody': [
    'Select a highlighted space next to the board. Rotate the tile until every touching edge matches: river to river, forest to forest and meadow to meadow. Then confirm.',
    'Выберите подсвеченную клетку рядом с полем. Поверните тайл так, чтобы все прилегающие стороны совпали: река с рекой, лес с лесом, луг с лугом. Подтвердите размещение.'
  ],
  'guide.claim': ['Choose a role.', 'Выберите занятие.'],
  'guide.claimBody': [
    'Place one figure on the new tile or pass. Numbers mark available features. A connected feature must have room for the role you choose.',
    'На новом тайле можно оставить одну фигуру или пропустить действие. Цифры указывают на доступные участки. В связанном участке не должно быть фигуры того же назначения.'
  ],
  'guide.grow': ['Develop the land.', 'Развивайте земли.'],
  'guide.growBody': [
    'Complete forests and rivers, extend hunting grounds and establish huts. Clans tied for the most figures on a feature each receive its full value.',
    'Завершайте леса и реки, расширяйте охотничьи угодья и стройте хижины. При равном большинстве кланы получают полную награду.'
  ],
  'guide.roles': ['What each figure does', 'Чем занимаются фигуры'],
  'guide.gatherer': [
    'scores 2 points per tile in a completed forest, plus 3 per mushroom. Completing a forest with a menhir grants one bonus tile if any remain.',
    'получает 2 очка за каждый тайл замкнутого леса и 3 за гриб. Менгир в завершённом лесу даёт дополнительный тайл, если он ещё есть в колоде.'
  ],
  'guide.fisher': [
    'scores 1 point per tile in a completed river, plus 1 per fish in that river and its terminal lakes. A lake separates its river segments.',
    'приносит по 1 очку за тайл завершённой реки и за каждую рыбу в ней и в завершающих её озёрах. Озеро разделяет отдельные рукава реки.'
  ],
  'guide.hunter': [
    'stays in a meadow until the end. Mammoths score 3, aurochs 2 and deer 1. Each tiger cancels one deer unless wildfire protects the meadow.',
    'остаётся на лугу до конца игры. Мамонт приносит 3 очка, тур — 2, олень — 1. Каждый тигр лишает луг одного оленя, если область не защищена огнём.'
  ],
  'guide.hut': [
    'scores 1 point at the end for each fish in its entire water system, including connected lakes.',
    'приносит в конце партии по 1 очку за рыбу в целой водной системе, включая связанные озёра.'
  ],
  'guide.special': ['Special lands and final scoring', 'Особые земли и финал'],
  'guide.specialBody': [
    'Menhir tiles can score immediately or change a feature’s value. A shaman can recall one of your figures. A logboat scores connected lakes; traps and wildfire affect the hunt. Clans tied for the highest total share victory.',
    'Менгирные тайлы могут дать немедленный эффект или изменить счёт области. Шаман позволяет вернуть свою фигуру. Плот и лодка связаны с водой, ловушки и огонь — с охотой. Ничья сохраняет победу за всеми лидерами.'
  ],
  'guide.camp': ['The winter camp', 'Правило зимовья'],
  'guide.campBody': [
    'In Tundra Clans, your first hut becomes your winter camp. At the end it earns 1 extra point for each tile touching one of its four sides, up to 4 points.',
    'Только в Tundra Clans первая хижина каждого клана становится зимовьем. В конце оно приносит по одному дополнительному очку за тайл на каждой из четырёх соседних сторон, максимум четыре.'
  ],
  'guide.controls': ['Controls and saving', 'Управление и сохранение'],
  'guide.controlsBody': [
    'Drag to pan. Pinch or scroll to zoom. With the board focused, use the arrows to select, R to rotate, Enter to confirm and Home to fit the board. Local games save on this device after each move.',
    'Перетаскивайте поле и меняйте масштаб щипком или колесом. При фокусе на поле используйте стрелки для выбора, R для поворота, Enter для подтверждения и Home для обзора. После каждого хода местная партия сохраняется на этом устройстве.'
  ],
  'settings.tilt': ['Angled board', 'Объёмный стол'],
  'settings.tiltBody': [
    'Tilt the map and give the tiles depth.',
    'Небольшой наклон карты и толщина тайлов.'
  ],
  'settings.hints': ['Turn hints', 'Подсказки хода'],
  'settings.hintsBody': [
    'Show a short explanation beside the board.',
    'Короткие пояснения рядом с полем.'
  ],
  'settings.art': ['Tile artwork', 'Оформление тайлов'],
  'settings.language': ['Language', 'Язык'],
  'skin.northern': ['Northern paintings', 'Северная живопись'],
  'skin.summer': ['Amber Valley', 'Янтарная долина'],
  'skin.ochre': ['Red Ochre', 'Красная охра'],
  'skin.snow': ['First Snow', 'Первый снег'],
  'skin.aurora': ['Polar Night', 'Полярная ночь'],
  'skin.woodcut': ['Woodcut', 'Гравюра'],
  'skin.living-ink': ['Living Ink', 'Живая тушь'],
  'skin.scout-marks': ['Scout Marks', 'Знаки следопыта'],
  'settings.lookScope': ['Your choice is saved for this mode on this device.', 'Выбор сохраняется на этом устройстве отдельно для каждого режима.'],
  'guide.wildlife': ['Animals and fish', 'Звери и рыбы'],
  'guide.lakeFish': ['Lake fish', 'Озёрная рыба'],
  'guide.riverFish': ['River fish', 'Речная рыба'],
  'guide.predator': ['Predator', 'Хищник'],
  'guide.mushroomMark': ['Mushrooms', 'Грибы'],
  'guide.meadowMarks': ['Matching signs join parts of the same meadow.', 'Одинаковые знаки связывают части одного луга.'],
  'guide.summerRoles': ['Valley fishers work from boats. Their huts have reed roofs.', 'В долине рыбаки выходят на лодках, а хижины кроют камышом.'],
  'guide.ochreRoles': ['Fishers cast from the bank. Look for the awning on a hut.', 'Рыбаки ловят с берега. Хижину можно узнать по навесу.'],
  'guide.snowRoles': ['Fishers work beside holes in the ice, close to the snow-covered huts.', 'Рядом с заснеженными хижинами рыбаки ловят в прорубях.'],
  'guide.auroraRoles': ['Fishers travel by kayak. Tall tents mark their camps.', 'Рыбаки выходят на каяках, а жилища отмечены высокими шатрами.'],
  'wildlife.summer.tiger': ['Tiger', 'Тигр'],
  'wildlife.summer.fish': ['Crucian carp', 'Карась'],
  'wildlife.summer.riverfish': ['Brown trout', 'Ручьевая форель'],
  'wildlife.ochre.tiger': ['Leopard', 'Леопард'],
  'wildlife.ochre.fish': ['Tilapia', 'Тиляпия'],
  'wildlife.ochre.riverfish': ['Barbel', 'Усач'],
  'wildlife.snow.tiger': ['Snow leopard', 'Ирбис'],
  'wildlife.snow.fish': ['Whitefish', 'Сиг'],
  'wildlife.snow.riverfish': ['Salmon', 'Лосось'],
  'wildlife.aurora.tiger': ['Lynx', 'Рысь'],
  'wildlife.aurora.fish': ['Char', 'Голец'],
  'wildlife.aurora.riverfish': ['Taimen', 'Таймень'],
  'skin.dawn': ['First Light', 'Первый свет'],
  'skin.trails': ['Trail Map', 'Карта троп'],
  'settings.early': [
    'First Light paints the 95 original tiles. Trail Map shows their historical diagrams.',
    '«Первый свет» создан для 95 тайлов ранней колоды. «Карта троп» показывает их исходные схемы.'
  ],
  'settings.current': [
    'The original game’s artwork. You can switch looks during play.',
    'Авторские наборы исходной игры. Можно переключать во время партии.'
  ],
  'action.done': ['Done', 'Готово'],
  'credits.title': ['About Tundra Clans', 'О Tundra Clans'],
  'credits.intro': [
    'A free board game about a northern valley, where each new settlement carries the story forward.',
    'Бесплатная настольная игра о северной долине, где каждое новое поселение продолжает историю предыдущего.'
  ],
  'credits.creators': [
    'Game by Ivan Oparin and Alesia Cherniavskaia.',
    'Авторы игры — Ivan Oparin и Alesia Cherniavskaia.'
  ],
  'credits.art': [
    'The illustrations and historical HG Classic tile sets are by Ivan Oparin. The valley panorama was created for Tundra Clans using image generation. The miniatures, new map and figure symbols are drawn in code for this game.',
    'Иллюстрации и исторические наборы тайлов HG Classic — работа Ивана Опарина. Панорама долины создана для Tundra Clans с помощью генерации изображений. Миниатюры, новая карта и знаки фигур нарисованы программно для этой игры.'
  ],
  'credits.fonts': [
    'Cormorant Garamond and Inter are distributed under the SIL Open Font License.',
    'Гарнитуры Cormorant Garamond и Inter распространяются по SIL Open Font License.'
  ],
  'credits.cormorant': ['Cormorant Garamond license', 'Лицензия Cormorant Garamond'],
  'credits.inter': ['Inter license', 'Лицензия Inter'],
  'credits.back': ['Back to credits', 'Назад к сведениям об игре'],
  'credits.reading': ['Loading the bundled notice…', 'Загружаем текст лицензии…'],
  'credits.failed': [
    'The bundled font notice could not be opened.',
    'Не удалось открыть встроенный текст лицензии.'
  ],
  'setup.clan': ['Clan', 'Клан'],
  'setup.seats': ['Number of players', 'Количество игроков'],
  'setup.deck': ['Deck', 'Колода'],
  'setup.current': ['New Horizons · 97 tiles', 'New Horizons · 97 тайлов'],
  'setup.early': ['Ancient Trails · 95 tiles', 'Ancient Trails · 95 тайлов'],
  'setup.seated': [
    'This device already has a seat in a room.',
    'На этом устройстве уже есть место в комнате.'
  ],
  'setup.openRoom': ['Open room', 'Открыть комнату'],
  'setup.name': ['Your clan name', 'Название вашего клана'],
  'setup.endpoint': ['Game server address', 'Адрес игрового сервера'],
  'setup.host': ['Create room', 'Создать комнату'],
  'setup.code': ['Join with a code', 'Войти по коду'],
  'setup.joinHint': ['Enter the code from your host.', 'Введите код, полученный от ведущего.'],
  'setup.hostHint': [
    'Share the room code with your friends. Each player joins from their own device.',
    'Отправьте друзьям код комнаты. Каждый игрок подключается со своего устройства.'
  ],
  'setup.networkDeck': [
    'Online games use New Horizons.',
    'В сетевой партии используется New Horizons.'
  ],
  'setup.endpointHint': [
    'Enter the room server’s HTTPS address.',
    'Укажите HTTPS-адрес сервера комнаты.'
  ],
  'setup.sameOrigin': [
    'This site’s server is used by default.',
    'По умолчанию используется сервер этого сайта.'
  ],
  'setup.new': ['New game', 'Новая партия'],
  'setup.rules': ['Ruleset ·', 'Набор правил ·'],
  'setup.local': ['Pass and play', 'На одном экране'],
  'setup.online': ['Online', 'По сети'],
  'setup.replace': [
    'Starting a local game will replace your save after confirmation.',
    'Новая местная партия заменит сохранённую после подтверждения.'
  ],
  'setup.play': ['Lay out the tiles', 'Разложить тайлы'],
  'setup.join': ['Join room', 'Войти в комнату'],
  'lobby.title': ['Game room', 'Игровая комната'],
  'lobby.forFriends': ['· Invite code', '· Код для друзей'],
  'lobby.players': ['Clans at the fire', 'Кланы у костра'],
  'lobby.copy': ['Copy code', 'Скопировать код'],
  'lobby.share': ['Share', 'Поделиться'],
  'lobby.you': ['· you', '· вы'],
  'lobby.present': ['in room', 'в комнате'],
  'lobby.away': ['disconnected', 'вне сети'],
  'lobby.offline': [
    'Offline. Showing the last known room roster.',
    'Офлайн. Показан последний состав комнаты.'
  ],
  'lobby.ready': [
    'Start when all your friends have joined.',
    'Начните, когда все друзья присоединятся.'
  ],
  'lobby.wait': ['The host will start the game.', 'Партию начнёт ведущий.'],
  'action.start': ['Start game', 'Начать партию'],
  'action.cancel': ['Cancel', 'Отмена'],
  'home.skip': ['Skip to game', 'Перейти к игре'],
  'home.camp': ['Camp', 'Лагерь'],
  'home.offline': ['Offline', 'Офлайн'],
  'home.eyebrow': ['A strategy board game', 'Настольная стратегия'],
  'home.intro': [
    'Guide your clan through a northern valley. Each tile reveals land to hunt, fish and build your first winter camp.',
    'Проведите свой клан через северную долину. Каждый тайл открывает землю для охоты, рыбной ловли и первого зимовья.'
  ],
  'home.how': ['How to play', 'Как играть'],
  'home.players': ['2–5 players', '2–5 игроков'],
  'home.tiles': ['Tile-laying game', 'Игра на тайлах'],
  'home.rules': ['Ruleset', 'Набор правил'],
  'home.campRule': [
    'Your clan’s first winter camp scores for the land around it.',
    'Первое зимовье клана приносит очки за соседние земли.'
  ],
  'home.classicRule': [
    'Original tiles, menhirs and classic scoring.',
    'Исходные тайлы, менгиры и классические правила подсчёта.'
  ],
  'home.credits': ['About the game and artwork', 'Об игре и иллюстрациях'],
  'home.description': [
    'Tundra Clans is a board game about life in the North. Build a world with tiles and play together on one screen or online.',
    'Tundra Clans — настольная стратегия о жизни на Севере. Собирайте мир из тайлов, играйте за одним столом или по сети.'
  ],
  'home.brand': ['Tundra Clans — camp', 'Tundra Clans — лагерь'],
  'home.menu': ['Main menu', 'Главное меню'],
  'home.saved': ['Saved games', 'Сохранённые партии'],
  'home.table': ['Game table', 'Игровой стол'],
  'confirm.leaveLobby': [
    'Your seat in the lobby will become available to another player.',
    'Место в лобби освободится для другого игрока.'
  ],
  'room.rate': [
    'Too many room requests. Try again in a minute.',
    'Слишком много запросов к комнате. Попробуйте через минуту.'
  ],
  'room.credentials': [
    'This device no longer has access to that seat.',
    'У этого устройства больше нет доступа к месту в комнате.'
  ],
  'room.origin': [
    'This game server does not accept connections from this site.',
    'Этот игровой сервер не принимает подключения с данного сайта.'
  ],
  'room.closed': ['The room has closed.', 'Комната закрыта.'],
  'room.max': ['All rooms are occupied. Try again later.', 'Все комнаты заняты. Попробуйте позже.'],
  'room.hostOnly': [
    'The host can start the game when at least two players have joined.',
    'Ведущий сможет начать партию, когда присоединятся хотя бы два игрока.'
  ],
  'room.seated': [
    'Leave your current room before joining another.',
    'Перед входом в другую комнату покиньте текущую.'
  ],
  'room.illegal': [
    'This move is no longer available. Check the latest board.',
    'Этот ход больше недоступен. Проверьте обновлённое поле.'
  ],
  'room.reconnect': [
    'Reconnect to the room before taking a turn.',
    'Чтобы сделать ход, подключитесь к комнате.'
  ]
});
