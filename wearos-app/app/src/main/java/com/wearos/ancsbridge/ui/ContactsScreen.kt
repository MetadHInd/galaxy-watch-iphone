package com.wearos.ancsbridge.ui

import android.app.RemoteInput
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Search
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.input.RemoteInputIntentHelper
import com.wearos.ancsbridge.calls.HandsFreeChannel
import com.wearos.ancsbridge.calls.HandsFreePhone
import com.wearos.ancsbridge.tools.WatchTools
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// The iPhone's own colors for lists in dark mode
private val Blue = Color(0xFF0A84FF)
private val Green = Color(0xFF30D158)
private val Gray = Color(0xFF98989F)
private val Field = Color(0xFF1C1C1E)
private val Line = Color(0xFF38383A)

/** Rows before the first letter: the title and the search. */
private const val HEAD = 2
private const val SEARCH = "search"

/** The iPhone's contact list on a round screen: everyone, by letter, with their photo. */
@Composable
fun ContactsScreen() {
    val context = LocalContext.current
    val phone = remember { HandsFreePhone(context.applicationContext) }
    val book = WatchTools.addressBook
    val sent = WatchTools.contacts.toList()
    val people = remember(book, sent) { People.of(book + sent) }
    var query by remember { mutableStateOf("") }
    var letters by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf<Person?>(null) }
    var status by remember { mutableStateOf<String?>(null) }
    var dialing by remember { mutableStateOf("") }
    var connecting by remember { mutableStateOf(false) }
    val rows = remember(people, query) { People.rows(if (query.isBlank()) people else People.find(people, query)) }
    val list = rememberScalingLazyListState(initialCenterItemIndex = 1)
    val scope = rememberCoroutineScope()

    fun call(number: String) {
        if (!phone.allowed()) { status = "Allow phone access to call."; return }
        if (connecting) return
        connecting = true
        status = "Connecting…"
        HandsFreeChannel.want(context)
        scope.launch {
            val ready = HandsFreeChannel.await(15_000, phone::linked)
            status = when {
                !ready -> "Your iPhone did not open the call channel. Keep it near and try again."
                phone.dial(number) -> "Calling…"
                else -> "The call could not start."
            }
            if (status != "Calling…") HandsFreeChannel.release()
            connecting = false
        }
    }
    val access = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { call(dialing) }
    val typing = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        result.data?.let(RemoteInput::getResultsFromIntent)?.getCharSequence(SEARCH)?.let {
            query = it.toString().trim()
            scope.launch { list.scrollToItem(1) }
        }
    }
    fun search() {
        val intent = RemoteInputIntentHelper.createActionRemoteInputIntent()
        RemoteInputIntentHelper.putRemoteInputsExtra(intent, listOf(RemoteInput.Builder(SEARCH).setLabel("Name").build()))
        runCatching { typing.launch(intent) }
    }

    BackHandler(enabled = letters || chosen != null || query.isNotEmpty()) {
        status = null
        when {
            letters -> letters = false
            chosen != null -> chosen = null
            else -> query = ""
        }
    }

    val person = chosen
    when {
        person != null -> Card(person, status) { number ->
            dialing = number
            if (phone.allowed()) call(number) else access.launch(HandsFreePhone.PERMISSIONS)
        }
        letters -> Letters(rows) { index ->
            letters = false
            scope.launch { list.scrollToItem(index + HEAD) }
        }
        people.isEmpty() -> Box(Modifier.fillMaxSize().padding(horizontal = 24.dp), contentAlignment = Alignment.Center) {
            Text("Turn on Share all contacts in WearBridge on your iPhone.", textAlign = TextAlign.Center)
        }
        else -> Everyone(rows, query, list, ::search, { letters = true }) { chosen = it }
    }
}

@Composable
private fun Everyone(rows: List<PeopleRow>, query: String, list: ScalingLazyListState,
                     search: () -> Unit, letters: () -> Unit, open: (Person) -> Unit) {
    ScreenScaffold(scrollState = list) {
        ScalingLazyColumn(state = list, modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(0.dp)) {
            item {
                Text(if (query.isEmpty()) "Contacts" else "“$query”", fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = 6.dp).semantics { heading() })
            }
            item {
                Row(Modifier.fillMaxWidth().padding(bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Pill(Modifier.weight(1f), "search a name or number", search) {
                        Icon(Icons.Rounded.Search, contentDescription = null, tint = Gray, modifier = Modifier.size(18.dp))
                        Text("Search", color = Gray, fontSize = 15.sp, modifier = Modifier.padding(start = 6.dp))
                    }
                    Pill(Modifier.width(56.dp), "jump to a letter", letters) {
                        Text("A–Z", color = Blue, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
            if (rows.isEmpty()) item { Text("No one with that name.", color = Gray, modifier = Modifier.padding(12.dp)) }
            items(rows) { row ->
                when (row) {
                    is PeopleRow.Letter -> Text(row.letter.toString(), color = Gray, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.fillMaxWidth().padding(start = 12.dp, top = 8.dp, bottom = 2.dp).semantics { heading() })
                    is PeopleRow.Entry -> PersonRow(row.person) { open(row.person) }
                }
            }
        }
        // Where the list is, while it moves. Tapping it opens the letters.
        val letter by remember(rows) { derivedStateOf { letterAt(rows, list.centerItemIndex - HEAD) } }
        var moving by remember { mutableStateOf(false) }
        LaunchedEffect(list.isScrollInProgress) {
            if (list.isScrollInProgress) moving = true else { delay(900); moving = false }
        }
        Box(Modifier.fillMaxSize().padding(end = 10.dp), contentAlignment = Alignment.CenterEnd) {
            AnimatedVisibility(moving && letter != null && rows.size > 20, enter = fadeIn(), exit = fadeOut()) {
                Box(Modifier.size(38.dp).clip(CircleShape).background(Blue).clickable(onClickLabel = "jump to a letter", onClick = letters),
                    contentAlignment = Alignment.Center) {
                    Text(letter?.toString().orEmpty(), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

private fun letterAt(rows: List<PeopleRow>, index: Int): Char? = when (val row = rows.getOrNull(index)) {
    is PeopleRow.Letter -> row.letter
    is PeopleRow.Entry -> People.letter(row.person.name)
    null -> null
}

@Composable
private fun Pill(modifier: Modifier, purpose: String, run: () -> Unit, content: @Composable RowScope.() -> Unit) {
    Row(modifier.height(40.dp).clip(CircleShape).background(Field).clickable(onClickLabel = purpose, role = Role.Button, onClick = run),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically, content = content)
}

@Composable
private fun PersonRow(person: Person, open: () -> Unit) {
    Column(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = open)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Avatar(person, 34.dp)
            Text(person.name, fontSize = 17.sp, lineHeight = 19.sp, maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 10.dp))
        }
        Box(Modifier.fillMaxWidth().padding(start = 52.dp, end = 12.dp).height(0.5.dp).background(Line))
    }
}

/** The contact's photo, or their initials on the iPhone's gray until it arrives. */
@Composable
internal fun Avatar(person: Person, size: Dp) {
    val contact = remember(person) { WatchTools.Contact(person.name, person.numbers.first()) }
    LaunchedEffect(contact) {
        // Names flying past do not ask
        delay(250)
        WatchTools.wantPhoto(contact)
    }
    val photo = WatchTools.photo(contact)
    Box(Modifier.size(size).clip(CircleShape).background(Brush.verticalGradient(listOf(Color(0xFFA5ABB9), Color(0xFF858994)))),
        contentAlignment = Alignment.Center) {
        if (photo != null) Image(photo, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        else {
            val initials = People.initials(person.name)
            val height = with(LocalDensity.current) { (size * 0.42f).toSp() }
            if (initials.isEmpty()) Icon(Icons.Rounded.Person, contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.62f))
            else Text(initials, color = Color.White, fontSize = height, lineHeight = height, fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
    }
}

@Composable
private fun Card(person: Person, status: String?, call: (String) -> Unit) {
    val state = rememberScalingLazyListState(initialCenterItemIndex = 1)
    ScreenScaffold(scrollState = state) {
        ScalingLazyColumn(state = state, modifier = Modifier.fillMaxSize().padding(horizontal = 14.dp)) {
            item { Avatar(person, 64.dp) }
            item {
                Text(person.name, fontSize = 20.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
                    maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 12.dp).semantics { heading() })
            }
            status?.let { item { Text(it, color = Gray, textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 8.dp)) } }
            items(person.numbers) { number ->
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(CircleShape).background(Field)
                    .clickable(onClickLabel = "call", role = Role.Button) { call(number) }.padding(start = 16.dp, end = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(number, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    Box(Modifier.size(38.dp).clip(CircleShape).background(Green), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Call, contentDescription = null, tint = Color.White, modifier = Modifier.size(20.dp))
                    }
                }
            }
        }
    }
}

/** Every letter that has someone, big enough to touch. */
@Composable
private fun Letters(rows: List<PeopleRow>, jump: (Int) -> Unit) {
    val lines = remember(rows) {
        rows.withIndex().filter { it.value is PeopleRow.Letter }.map { (it.value as PeopleRow.Letter).letter to it.index }.chunked(4)
    }
    val state = rememberScalingLazyListState()
    ScreenScaffold(scrollState = state) {
        ScalingLazyColumn(state = state, modifier = Modifier.fillMaxSize()) {
            items(lines) { line ->
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    for ((letter, index) in line) {
                        Box(Modifier.size(42.dp).clip(CircleShape).background(Field)
                            .clickable(role = Role.Button) { jump(index) }, contentAlignment = Alignment.Center) {
                            Text(letter.toString(), color = Blue, fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
        }
    }
}
