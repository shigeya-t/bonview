package io.github.shigeya_t.bonview.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AccessTime
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.PrimaryScrollableTabRow
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shigeya_t.bonview.ChannelEntry
import io.github.shigeya_t.bonview.Genre
import io.github.shigeya_t.bonview.GuideEvent
import io.github.shigeya_t.bonview.PlayerModel
import io.github.shigeya_t.bonview.SessionState.Connection
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val jst: ZoneId = ZoneId.of("Asia/Tokyo")
private val columnWidth = 140.dp
private val timeColumnWidth = 28.dp
private val headerHeight = 48.dp
/** Height of one minute. */
private val minuteHeight = 2.5.dp
private val dayFormat = DateTimeFormatter.ofPattern("M/d(E)", Locale.JAPAN)
private val timeFormat = DateTimeFormatter.ofPattern("H:mm", Locale.JAPAN)

/** Start (04:00 JST) of the broadcast day containing `t`. */
private fun broadcastDay(t: ZonedDateTime): ZonedDateTime =
  t.minusHours(4).toLocalDate().atTime(4, 0).atZone(jst)

private fun nowJst(): ZonedDateTime = ZonedDateTime.now(jst)

/** 番組表: one column per channel list entry of a tuning space, one broadcast day at a time. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GuideScreen(model: PlayerModel, onBack: () -> Unit, onWatch: () -> Unit) {
  // Only what this screen shows: the whole state changes twice a second while playing.
  val epgLastEnd by model.stateOf { it.epgLastEnd }
  val epgVersion by model.stateOf { it.epgVersion }
  val connected by model.stateOf { it.connection == Connection.CONNECTED }
  val entries by model.entries.collectAsState()
  val hidden by model.hidden.collectAsState()
  val visible = remember(entries, hidden) { entries.filter { it.id !in hidden } }
  val spaces = remember(visible) { visible.map { it.channel.spaceName }.distinct() }
  var spaceName by rememberSaveable { mutableStateOf("") }
  val space = spaceName.takeIf { it in spaces } ?: spaces.firstOrNull()
  // The same list while nothing changes, so the grid is not composed again.
  val columns = remember(visible, space) { visible.filter { it.channel.spaceName == space } }
  var dayOffset by rememberSaveable { mutableIntStateOf(0) }
  var selected by remember { mutableStateOf<Pair<ChannelEntry, GuideEvent>?>(null) }
  // Search (as in the Apple apps): the field in the app bar, and what is searched for a moment
  // after typing stops. The genre filter dims other programmes in the grid and narrows the results.
  var searchOpen by rememberSaveable { mutableStateOf(false) }
  var query by rememberSaveable { mutableStateOf("") }
  var appliedQuery by rememberSaveable { mutableStateOf("") }
  var genre by rememberSaveable { mutableIntStateOf(-1) }
  LaunchedEffect(query) {
    if (query.isNotBlank()) delay(250)
    appliedQuery = query
  }
  val searching = searchOpen && appliedQuery.isNotBlank()
  val closeSearch = { searchOpen = false; query = ""; appliedQuery = "" }
  BackHandler(enabled = searchOpen) { closeSearch() }
  // Moves the now line, the past / on-air marks and the broadcast day.
  val now by produceState(System.currentTimeMillis() / 1000.0) {
    while (true) {
      delay(60_000 - System.currentTimeMillis() % 60_000)
      value = System.currentTimeMillis() / 1000.0
    }
  }

  val today = broadcastDay(Instant.ofEpochSecond(now.toLong()).atZone(jst))
  val dayStart = today.plusDays(dayOffset.toLong())
  val dayCount = epgLastEnd?.let { last ->
    val lastDay = broadcastDay(Instant.ofEpochSecond(last.toLong() - 1).atZone(jst))
    (java.time.Duration.between(today, lastDay).toDays() + 1).toInt().coerceIn(1, 9)
  } ?: 1

  val verticalScroll = rememberScrollState()
  var scrolledToNow by rememberSaveable { mutableStateOf(false) }
  val scope = rememberCoroutineScope()
  val density = LocalDensity.current
  fun scrollToNow() {
    // One hour before the current hour, so the now line sits a little below the header.
    val now = nowJst()
    val hour = ((now.hour - 4 + 24) % 24 - 1).coerceAtLeast(0)
    scope.launch { verticalScroll.animateScrollTo(with(density) { (minuteHeight * 60 * hour).roundToPx() }) }
  }

  Scaffold(
    topBar = {
      // The day navigation lives in the app bar, so the grid keeps its height in landscape.
      TopAppBar(
        title = {
          if (searchOpen) {
            val focus = remember { FocusRequester() }
            LaunchedEffect(Unit) { focus.requestFocus() }
            TextField(
              query, onValueChange = { query = it },
              placeholder = { Text("番組を検索") },
              singleLine = true,
              trailingIcon = {
                if (query.isNotEmpty()) IconButton(onClick = { query = "" }) { Icon(Icons.Filled.Clear, contentDescription = "消去") }
              },
              colors = TextFieldDefaults.colors(
                focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent,
                focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent,
              ),
              keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
              modifier = Modifier.fillMaxWidth().focusRequester(focus),
            )
            return@TopAppBar
          }
          Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { dayOffset-- }, enabled = dayOffset > 0) { Icon(Icons.Filled.ChevronLeft, contentDescription = "前の日") }
            // Tap the date to jump to any day of the guide.
            var dayMenu by remember { mutableStateOf(false) }
            Box {
              Text(
                dayStart.format(dayFormat), style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.clip(MaterialTheme.shapes.small).clickable { dayMenu = true }.padding(horizontal = 4.dp, vertical = 2.dp),
              )
              DropdownMenu(expanded = dayMenu, onDismissRequest = { dayMenu = false }) {
                for (i in 0 until dayCount) {
                  DropdownMenuItem(
                    text = { Text(today.plusDays(i.toLong()).format(dayFormat) + if (i == 0) "（今日）" else "") },
                    leadingIcon = { if (i == dayOffset) Icon(Icons.Filled.Check, contentDescription = "選択中") else Spacer(Modifier.size(24.dp)) },
                    onClick = { dayOffset = i; dayMenu = false },
                  )
                }
              }
            }
            IconButton(onClick = { dayOffset++ }, enabled = dayOffset + 1 < dayCount) {
              Icon(Icons.Filled.ChevronRight, contentDescription = "次の日")
            }
          }
        },
        navigationIcon = {
          IconButton(onClick = if (searchOpen) closeSearch else onBack) {
            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = if (searchOpen) "検索を終了" else "戻る")
          }
        },
        actions = {
          if (!searchOpen) {
            IconButton(onClick = { searchOpen = true }) { Icon(Icons.Filled.Search, contentDescription = "番組を検索") }
          }
          GenreButton(genre) { genre = it }
          if (!searchOpen) {
            IconButton(onClick = { dayOffset = 0; scrollToNow() }) { Icon(Icons.Filled.AccessTime, contentDescription = "現在") }
          }
        },
      )
    },
  ) { padding ->
    Column(Modifier.padding(padding).fillMaxSize()) {
      if (columns.isEmpty()) {
        Text(
          "チャンネルがありません。番組表にはチャンネルスキャンの結果を使います。",
          modifier = Modifier.padding(24.dp).weight(1f),
        )
      } else if (searching) {
        // Every tuning space.
        GuideSearchResults(model, visible, appliedQuery, genre.takeIf { it >= 0 }, now, epgVersion, Modifier.weight(1f)) { e, ev ->
          selected = e to ev
        }
      } else {
        if (spaces.size > 1) {
          PrimaryScrollableTabRow(selectedTabIndex = spaces.indexOf(space).coerceAtLeast(0), edgePadding = 8.dp) {
            spaces.forEach { s -> Tab(selected = s == space, onClick = { spaceName = s }, text = { Text(s) }) }
          }
        }
        val from = dayStart.toEpochSecond().toDouble()
        val to = from + 24 * 3600
        val events by produceState(initialValue = columns.map { emptyList<GuideEvent>() }, columns, from, epgVersion) {
          value = model.guide(columns, from, to)
        }
        // Once: coming back from the search results keeps where the grid was.
        LaunchedEffect(Unit) {
          if (!scrolledToNow) {
            scrolledToNow = true
            scrollToNow()
          }
        }
        GuideGrid(
          model, columns, events, from, now, genre.takeIf { it >= 0 }, verticalScroll, Modifier.weight(1f),
          onTune = { model.tune(it); onWatch() },
        ) { e, ev ->
          selected = e to ev
        }
      }
      HorizontalDivider()
      GuideGrabStatus(model, Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
    }
  }

  selected?.let { (entry, event) ->
    ModalBottomSheet(onDismissRequest = { selected = null }) {
      EventDetail(model, entry, event, connected = connected) {
        model.tune(entry)
        selected = null
        onWatch()
      }
    }
  }
}

@Composable
private fun GuideGrid(
  model: PlayerModel,
  columns: List<ChannelEntry>,
  events: List<List<GuideEvent>>,
  dayStart: Double,
  now: Double,
  genre: Int?,
  verticalScroll: androidx.compose.foundation.ScrollState,
  modifier: Modifier,
  onTune: (ChannelEntry) -> Unit,
  onSelect: (ChannelEntry, GuideEvent) -> Unit,
) {
  val dayHeight = minuteHeight * (24 * 60)
  val showNow = now >= dayStart && now < dayStart + 24 * 3600
  // Only the channels on screen are composed: each one is a header over its column of events,
  // so they scroll sideways together. The time column and every event column share the vertical
  // scroll.
  Row(modifier) {
    Column(Modifier.width(timeColumnWidth)) {
      Spacer(Modifier.width(timeColumnWidth).height(headerHeight).background(MaterialTheme.colorScheme.surfaceContainer))
      Column(Modifier.weight(1f).verticalScroll(verticalScroll)) {
        for (i in 0 until 24) {
          Text(
            "${(i + 4) % 24}",
            fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.width(timeColumnWidth).height(minuteHeight * 60)
              .background(MaterialTheme.colorScheme.onSurface.copy(alpha = if (i % 2 == 0) 0.06f else 0.12f))
              .padding(top = 2.dp),
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
          )
        }
      }
    }
    LazyRow(Modifier.weight(1f).fillMaxHeight()) {
      itemsIndexed(columns, key = { _, e -> e.id }) { i, e ->
        Column(Modifier.width(columnWidth).fillMaxHeight()) {
          Column(
            Modifier.width(columnWidth).height(headerHeight).background(MaterialTheme.colorScheme.surfaceContainer)
              .clickable { onTune(e) }.border(0.25.dp, MaterialTheme.colorScheme.outlineVariant),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
          ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
              e.numberText?.let { Text(it, fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant) }
              StationLogo(model, e.channel.originalNetworkId, e.service.id, height = 12.dp)
            }
            Text(e.service.displayName, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
          }
          Box(Modifier.weight(1f).verticalScroll(verticalScroll)) {
            Box(Modifier.width(columnWidth).height(dayHeight).border(0.25.dp, MaterialTheme.colorScheme.outlineVariant)) {
              for (ev in events.getOrNull(i).orEmpty()) {
                val s = maxOf(ev.start, dayStart)
                val en = minOf(ev.end, dayStart + 24 * 3600)
                EventBlock(
                  ev, past = ev.end <= now, onAir = ev.start <= now && now < ev.end, dimmed = genre != null && ev.genre != genre,
                  modifier = Modifier.offset(y = minuteHeight * ((s - dayStart) / 60).toFloat())
                    .width(columnWidth).height(maxOf(minuteHeight * ((en - s) / 60).toFloat(), 1.dp))
                    .clickable { onSelect(e, ev) },
                )
              }
              if (showNow) {
                Box(
                  Modifier.offset(y = minuteHeight * ((now - dayStart) / 60).toFloat())
                    .width(columnWidth).height(1.5.dp).background(Color.Red),
                )
              }
            }
          }
        }
      }
    }
  }
}

private fun genreColor(genre: Int?): Color {
  val hue = genre?.let { Genre.hues.getOrNull(it) } ?: return Color.Gray
  return Color.hsv(hue * 360f, 0.6f, 0.85f)
}

@Composable
private fun EventBlock(ev: GuideEvent, past: Boolean, onAir: Boolean, dimmed: Boolean, modifier: Modifier) {
  val base = MaterialTheme.colorScheme.surface
  Column(
    modifier
      // Not of the genre filtered for.
      .alpha(if (dimmed) 0.3f else 1f)
      .background(base)
      .background(genreColor(ev.genre).copy(alpha = if (past) 0.10f else 0.28f))
      .then(if (onAir) Modifier.border(1.5.dp, MaterialTheme.colorScheme.primary) else Modifier.border(0.25.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.5f)))
      .padding(horizontal = 4.dp, vertical = 2.dp),
  ) {
    val alpha = if (past) 0.6f else 1f
    val minute = Instant.ofEpochSecond(ev.start.toLong()).atZone(jst).minute
    Row(verticalAlignment = Alignment.Top) {
      Text("%02d".format(minute), fontSize = 10.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = alpha))
      Spacer(Modifier.width(4.dp))
      Text(ev.title, fontSize = 12.sp, lineHeight = 15.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface.copy(alpha = alpha))
    }
    if (ev.text.isNotEmpty()) {
      Text(ev.text, fontSize = 10.sp, lineHeight = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = alpha))
    }
  }
}

/** The genre filter: all genres or one (content_nibble_level_1). */
@Composable
private fun GenreButton(genre: Int, onGenre: (Int) -> Unit) {
  var open by remember { mutableStateOf(false) }
  Box {
    IconButton(onClick = { open = true }) {
      Icon(
        Icons.Filled.FilterList, contentDescription = Genre.name(genre)?.let { "ジャンル: $it" } ?: "ジャンル",
        tint = if (genre >= 0) MaterialTheme.colorScheme.primary else androidx.compose.material3.LocalContentColor.current,
      )
    }
    DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
      (listOf(-1 to "すべてのジャンル") + Genre.names.mapIndexed { i, n -> i to n }).forEach { (i, name) ->
        DropdownMenuItem(
          text = { Text(name) },
          leadingIcon = { if (i == genre) Icon(Icons.Filled.Check, contentDescription = "選択中") else Spacer(Modifier.size(24.dp)) },
          onClick = { onGenre(i); open = false },
        )
      }
    }
  }
}

/**
 * Search results: programmes from now on of every channel in the list, by start time, under a
 * heading per broadcast day.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun GuideSearchResults(
  model: PlayerModel,
  entries: List<ChannelEntry>,
  query: String,
  genre: Int?,
  now: Double,
  epgVersion: Int,
  modifier: Modifier,
  onSelect: (ChannelEntry, GuideEvent) -> Unit,
) {
  val limit = 500
  val hits by produceState<List<Pair<ChannelEntry, GuideEvent>>?>(null, entries, query, genre, now, epgVersion) {
    value = model.searchGuide(entries, query, genre, now, limit)
  }
  val list = hits ?: return Box(modifier)
  if (list.isEmpty()) {
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
      Text("「$query」に一致する番組はありません", color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(24.dp))
    }
    return
  }
  val days = remember(list) {
    list.groupBy { broadcastDay(Instant.ofEpochSecond(it.second.start.toLong()).atZone(jst)) }
  }
  LazyColumn(modifier.fillMaxWidth()) {
    item {
      Text(
        if (list.size >= limit) "$limit 件以上（先頭の $limit 件）" else "${list.size} 件",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
      )
    }
    for ((day, hits) in days) {
      stickyHeader(key = "day-$day") {
        Text(
          day.format(dayFormat), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
          modifier = Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(horizontal = 16.dp, vertical = 6.dp),
        )
      }
      items(hits, key = { (e, ev) -> "${e.id}-${ev.id}" }) { (e, ev) ->
        SearchResultRow(model, e, ev, now) { onSelect(e, ev) }
        HorizontalDivider()
      }
    }
  }
}

@Composable
private fun SearchResultRow(model: PlayerModel, e: ChannelEntry, ev: GuideEvent, now: Double, onClick: () -> Unit) {
  Column(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
      val start = Instant.ofEpochSecond(ev.start.toLong()).atZone(jst)
      val end = Instant.ofEpochSecond(ev.end.toLong()).atZone(jst)
      val secondary = MaterialTheme.colorScheme.onSurfaceVariant
      Text("${start.format(timeFormat)}〜${end.format(timeFormat)}", style = MaterialTheme.typography.bodySmall, color = secondary)
      StationLogo(model, e.channel.originalNetworkId, e.service.id, height = 12.dp)
      Text(
        listOfNotNull(e.numberText, e.service.displayName).joinToString(" "),
        style = MaterialTheme.typography.bodySmall, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = Modifier.weight(1f, fill = false),
      )
      if (ev.start <= now) Text("放送中", style = MaterialTheme.typography.bodySmall, color = Color.Red)
      Spacer(Modifier.weight(1f))
      Genre.name(ev.genre)?.let {
        Text(
          it, style = MaterialTheme.typography.labelSmall,
          modifier = Modifier.background(genreColor(ev.genre).copy(alpha = 0.35f), MaterialTheme.shapes.small)
            .padding(horizontal = 6.dp, vertical = 1.dp),
        )
      }
    }
    Text(ev.title, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
  }
}

/** Full programme information, in a bottom sheet. */
@Composable
private fun EventDetail(model: PlayerModel, entry: ChannelEntry, event: GuideEvent, connected: Boolean, onWatch: () -> Unit) {
  val full by produceState(initialValue = event, entry, event) { value = model.guideEvent(entry, event) ?: event }
  // The text can be selected and copied, as in the Apple apps.
  SelectionContainer {
  Column(
    Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp),
    verticalArrangement = Arrangement.spacedBy(8.dp),
  ) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
      StationLogo(model, entry.channel.originalNetworkId, entry.service.id, height = 18.dp)
      Text(
        listOfNotNull(entry.numberText, entry.service.displayName).joinToString(" "),
        style = MaterialTheme.typography.labelLarge, modifier = Modifier.weight(1f),
      )
      Genre.name(full.genre)?.let {
        Text(
          it, style = MaterialTheme.typography.labelSmall,
          modifier = Modifier.background(genreColor(full.genre).copy(alpha = 0.35f), MaterialTheme.shapes.small)
            .padding(horizontal = 6.dp, vertical = 2.dp),
        )
      }
    }
    val start = Instant.ofEpochSecond(full.start.toLong()).atZone(jst)
    val end = Instant.ofEpochSecond(full.end.toLong()).atZone(jst)
    Text(
      "${start.format(dayFormat)} ${start.format(timeFormat)}〜${end.format(timeFormat)}",
      style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    Text(full.title, style = MaterialTheme.typography.titleMedium)
    Button(onClick = onWatch, enabled = connected) { Text("このチャンネルを視聴") }
    if (full.text.isNotEmpty()) Text(full.text, style = MaterialTheme.typography.bodyMedium)
    for ((heading, text) in full.extended) {
      Column {
        if (heading.isNotEmpty()) {
          Text(heading, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Text(text, style = MaterialTheme.typography.bodyMedium)
      }
    }
  }
  }
}

/** Acquisition status and the grab / cancel button (guide screen and settings). */
@Composable
fun GuideGrabStatus(model: PlayerModel, modifier: Modifier = Modifier) {
  val grab by model.stateOf { it.grab }
  val canGrab by model.stateOf { it.connection == Connection.CONNECTED && it.scan?.running != true }
  val lastGrab by model.epgLastGrab.collectAsState()
  val entries by model.entries.collectAsState()
  Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    val grab = grab
    if (grab?.running == true) {
      Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        LinearProgressIndicator(
          progress = { if (grab.total > 0) grab.index.toFloat() / grab.total else 0f },
          modifier = Modifier.fillMaxWidth(),
        )
        Text(
          "番組表を取得中 ${minOf(grab.index + 1, grab.total)}/${grab.total}  ${grab.current}",
          style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
      }
      TextButton(onClick = model::cancelEpgGrab) { Text("中止") }
    } else {
      val problem = grab?.error ?: grab?.warning
      val text = problem
        ?: if (lastGrab > 0) {
          val t = Instant.ofEpochMilli(lastGrab).atZone(jst)
          "最終取得: ${t.format(dayFormat)} ${t.format(timeFormat)}"
        } else {
          "番組表はまだ取得していません"
        }
      Text(
        text, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis,
        color = if (problem != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.weight(1f),
      )
      TextButton(
        onClick = model::startEpgGrab,
        enabled = canGrab && entries.isNotEmpty(),
      ) { Text("番組表を取得") }
    }
  }
}
