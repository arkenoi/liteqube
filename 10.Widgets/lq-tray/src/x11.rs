//! Everything that talks to the X server: putting icons into the tray, and pictures into windows.
//!
//! The tray is a window of another program: Qubes' GUI agent in a qube, the panel in dom0. The
//! rules between it and us are the "System Tray Protocol" and "XEmbed" of freedesktop.org.

use crate::draw::Canvas;
use std::error::Error;
use x11rb::connection::Connection;
use x11rb::properties::WmSizeHints;
use x11rb::protocol::xproto::*;
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;
use x11rb::{COPY_DEPTH_FROM_PARENT, COPY_FROM_PARENT, CURRENT_TIME, NONE};

pub type Result<T> = std::result::Result<T, Box<dyn Error>>;

x11rb::atom_manager! {
    pub Atoms: AtomsCookie {
        MANAGER,
        UTF8_STRING,
        _NET_WM_NAME,
        _NET_SYSTEM_TRAY_OPCODE,
        _NET_SYSTEM_TRAY_VISUAL,
        _NET_WM_WINDOW_TYPE,
        _NET_WM_WINDOW_TYPE_POPUP_MENU,
        _NET_WORKAREA,
        _XEMBED_INFO,
    }
}

pub struct Display {
    pub connection: RustConnection,
    pub atoms: Atoms,
    pub screen: Screen,
    /// The name (as an atom) that the tray's window goes by
    tray_name: Atom,
    gc: Gcontext,
}

impl Display {
    pub fn open() -> Result<Display> {
        let (connection, number) = x11rb::connect(None)?;
        let screen = connection.setup().roots[number].clone();
        if screen.root_depth != 24 {
            return Err("this needs a screen with 24 bit colour".into());
        }
        let atoms = Atoms::new(&connection)?.reply()?;
        let tray_name = connection.intern_atom(false, format!("_NET_SYSTEM_TRAY_S{number}").as_bytes())?.reply()?.atom;
        let gc = connection.generate_id()?;
        connection.create_gc(gc, screen.root, &CreateGCAux::new())?;
        // a tray that starts later than we do says so to everybody who watches the root window
        let watch = ChangeWindowAttributesAux::new().event_mask(EventMask::STRUCTURE_NOTIFY);
        connection.change_window_attributes(screen.root, &watch)?;
        connection.flush()?;
        Ok(Display { connection, atoms, screen, tray_name, gc })
    }

    /// The window of the tray, if there is one. We will hear when it goes away.
    pub fn tray(&self) -> Result<Option<Window>> {
        let owner = self.connection.get_selection_owner(self.tray_name)?.reply()?.owner;
        if owner == NONE {
            return Ok(None);
        }
        let watch = ChangeWindowAttributesAux::new().event_mask(EventMask::STRUCTURE_NOTIFY);
        // it may be gone already: then there is no tray
        Ok(self.connection.change_window_attributes(owner, &watch)?.check().is_ok().then_some(owner))
    }

    /// Does this message say that a tray has started?
    pub fn is_new_tray(&self, message: &ClientMessageEvent) -> bool {
        message.type_ == self.atoms.MANAGER && message.data.as_data32()[1] == self.tray_name
    }

    /// Make an icon window and ask the tray to take it in. It decides on the size and shows it.
    pub fn new_icon(&self, tray: Window) -> Result<Icon> {
        let c = &self.connection;
        // a tray that can show see-through icons names the visual for them
        let visual = c.get_property(false, tray, self.atoms._NET_SYSTEM_TRAY_VISUAL, AtomEnum::VISUALID, 0, 1)?.reply()?;
        let visual = visual.value32().and_then(|mut ids| ids.next());
        let see_through = visual.filter(|&id| self.depth_of(id) == Some(32));

        let window = c.generate_id()?;
        // keys and focus are for the menu, see take_keys
        let events = EventMask::EXPOSURE | EventMask::STRUCTURE_NOTIFY | EventMask::BUTTON_PRESS | EventMask::KEY_PRESS
            | EventMask::FOCUS_CHANGE | EventMask::ENTER_WINDOW | EventMask::LEAVE_WINDOW;
        let mut attributes = CreateWindowAux::new().event_mask(events).border_pixel(0).background_pixel(0);
        let (mut depth, mut gc) = (COPY_DEPTH_FROM_PARENT, self.gc);
        if let Some(visual) = see_through {
            let colormap = c.generate_id()?;
            c.create_colormap(ColormapAlloc::NONE, colormap, self.screen.root, visual)?;
            attributes = attributes.colormap(colormap);
            depth = 32;
        }
        let visual = see_through.unwrap_or(COPY_FROM_PARENT);
        c.create_window(depth, window, self.screen.root, 0, 0, 24, 24, 0, WindowClass::INPUT_OUTPUT, visual, &attributes)?;
        if see_through.is_some() {
            // a graphics context is good for one depth only
            gc = c.generate_id()?;
            c.create_gc(gc, window, &CreateGCAux::new())?;
        }
        // version 0 of the protocol, and "please show me"
        c.change_property32(PropMode::REPLACE, window, self.atoms._XEMBED_INFO, self.atoms._XEMBED_INFO, &[0, 1])?;
        // Xfce's panel hides an icon that names no smallest size
        WmSizeHints { min_size: Some((22, 22)), ..Default::default() }.set_normal_hints(c, window)?;
        const REQUEST_DOCK: u32 = 0;
        let message = [CURRENT_TIME, REQUEST_DOCK, window, 0, 0];
        let message = ClientMessageEvent::new(32, tray, self.atoms._NET_SYSTEM_TRAY_OPCODE, message);
        c.send_event(false, tray, EventMask::NO_EVENT, message)?;
        c.flush()?;
        Ok(Icon { window, gc, size: (24, 24), see_through: see_through.is_some() })
    }

    fn depth_of(&self, visual: Visualid) -> Option<u8> {
        self.screen.allowed_depths.iter().find(|d| d.visuals.iter().any(|v| v.visual_id == visual)).map(|d| d.depth)
    }

    pub fn set_title(&self, window: Window, title: &str) -> Result<()> {
        let c = &self.connection;
        c.change_property8(PropMode::REPLACE, window, self.atoms._NET_WM_NAME, self.atoms.UTF8_STRING, title.as_bytes())?;
        Ok(())
    }

    pub fn show(&self, icon: &Icon, canvas: &Canvas) -> Result<()> {
        self.put(icon.window, icon.gc, if icon.see_through { 32 } else { 24 }, canvas)
    }

    /// Open a menu of this size at an icon. The window manager leaves it alone; Qubes puts a frame in
    /// the qube's colour around it.
    pub fn open_menu(&self, title: &str, icon: &Icon, size: (u16, u16)) -> Result<Window> {
        let c = &self.connection;
        let events = EventMask::EXPOSURE | EventMask::BUTTON_PRESS | EventMask::POINTER_MOTION | EventMask::LEAVE_WINDOW;
        let attributes = CreateWindowAux::new().event_mask(events).override_redirect(1);
        let (window, copy) = (c.generate_id()?, COPY_FROM_PARENT);
        let (x, y) = self.menu_place(icon, size)?;
        c.create_window(24, window, self.screen.root, x, y, size.0, size.1, 0, WindowClass::INPUT_OUTPUT, copy, &attributes)?;
        self.set_title(window, title)?;
        c.change_property8(PropMode::REPLACE, window, AtomEnum::WM_NAME, AtomEnum::STRING, title.as_bytes())?;
        c.change_property8(PropMode::REPLACE, window, AtomEnum::WM_CLASS, AtomEnum::STRING, b"lq-tray\0lq-tray\0")?;
        let a = &self.atoms;
        c.change_property32(PropMode::REPLACE, window, a._NET_WM_WINDOW_TYPE, AtomEnum::ATOM, &[a._NET_WM_WINDOW_TYPE_POPUP_MENU])?;
        c.map_window(window)?;
        c.flush()?;
        Ok(window)
    }

    /// Let the keys go to an icon that was clicked. When it loses them, the user has clicked elsewhere:
    /// then the menu closes. For the icon of a qube, Qubes does the same in dom0. Other programs hold
    /// on to mouse and keyboard while a menu is open, but then the screen can't be locked.
    pub fn take_keys(&self, icon: &Icon) -> Result<()> {
        self.connection.set_input_focus(InputFocus::PARENT, icon.window, CURRENT_TIME)?;
        self.connection.flush()?;
        Ok(())
    }

    /// Give a menu another size. Above a panel at the bottom of the screen it has to move, too.
    pub fn resize_menu(&self, menu: Window, icon: &Icon, size: (u16, u16)) -> Result<()> {
        let (x, y) = self.menu_place(icon, size)?;
        let place = ConfigureWindowAux::new().x(x as i32).y(y as i32).width(size.0 as u32).height(size.1 as u32);
        self.connection.configure_window(menu, &place)?;
        Ok(())
    }

    /// Where a menu goes: below its icon, or above it when the icon is in the lower half of the screen
    fn menu_place(&self, icon: &Icon, size: (u16, u16)) -> Result<(i16, i16)> {
        let corner = self.connection.translate_coordinates(icon.window, self.screen.root, 0, 0)?.reply()?;
        let (left, top) = (corner.dst_x as i32, corner.dst_y as i32);
        let (width, height) = (size.0 as i32, size.1 as i32);
        // the part of the screen without panels; core-control doesn't know it, but there Qubes sees to it
        let area = self.connection.get_property(false, self.screen.root, self.atoms._NET_WORKAREA, AtomEnum::CARDINAL, 0, 4)?.reply()?;
        let area: Vec<i32> = area.value32().map_or(Vec::new(), |numbers| numbers.map(|n| n as i32).collect());
        let screen = [0, 0, self.screen.width_in_pixels as i32, self.screen.height_in_pixels as i32];
        let [area_x, area_y, area_width, area_height] = area.try_into().unwrap_or(screen);

        let below = top + (icon.size.1 as i32) / 2 < screen[3] / 2;
        let y = if below { top + icon.size.1 as i32 } else { top - height };
        let x = left.min(area_x + area_width - width).max(area_x);
        Ok((x as i16, y.min(area_y + area_height - height).max(area_y) as i16))
    }

    pub fn paint(&self, window: Window, canvas: &Canvas) -> Result<()> {
        self.put(window, self.gc, 24, canvas)
    }

    pub fn close(&self, window: Window) -> Result<()> {
        self.connection.destroy_window(window)?;
        self.connection.flush()?;
        Ok(())
    }

    /// What a key press means to us
    pub fn key(&self, press: &KeyPressEvent) -> Result<Key> {
        let mapping = self.connection.get_keyboard_mapping(press.detail, 1)?.reply()?;
        let symbols: Vec<Keysym> = mapping.keysyms;
        let held = |key: KeyButMask| u16::from(press.state) & u16::from(key) != 0;
        // the symbols of a key: plain and with Shift for the first layout, the same for the second
        // layout, then with AltGr (MOD5) for both. Bits 13 and 14 of the state say which layout is on.
        let second_layout = u16::from(press.state) >> 13 & 3 != 0;
        let column = if held(KeyButMask::MOD5) { 4 } else { 0 } + if second_layout { 2 } else { 0 };
        let symbol = |shift: usize| symbols.get(column + shift).copied().unwrap_or(0);
        let mut found = symbol(held(KeyButMask::SHIFT) as usize);
        if found == 0 {
            found = symbol(0);
        }
        let character = char::from_u32(found).filter(|c| (' '..='~').contains(c));
        Ok(match (found, character) {
            (0xff1b, _) => Key::Escape,
            (0xff0d | 0xff8d, _) => Key::Enter,
            (0xff08, _) => Key::Backspace,
            // the digits of the number pad
            (0xffb0..=0xffb9, _) => Key::Character((b'0' + (found - 0xffb0) as u8) as char),
            _ if held(KeyButMask::CONTROL) || held(KeyButMask::MOD1) => Key::Other,
            (_, Some(c)) if held(KeyButMask::LOCK) && c.is_ascii_alphabetic() => {
                Key::Character(if held(KeyButMask::SHIFT) { c.to_ascii_lowercase() } else { c.to_ascii_uppercase() })
            }
            (_, Some(c)) => Key::Character(c),
            _ => Key::Other,
        })
    }

    /// Send the picture, in stripes: one request has room for 256 KiB
    fn put(&self, window: Window, gc: Gcontext, depth: u8, canvas: &Canvas) -> Result<()> {
        let lines = (60_000 / canvas.width).max(1);
        for (n, stripe) in canvas.pixels.chunks(lines * canvas.width).enumerate() {
            let bytes: Vec<u8> = stripe.iter().flat_map(|pixel| self.pixel_bytes(*pixel)).collect();
            let height = (stripe.len() / canvas.width) as u16;
            let (format, top) = (ImageFormat::Z_PIXMAP, (n * lines) as i16);
            self.connection.put_image(format, window, gc, canvas.width as u16, height, 0, top, 0, depth, &bytes)?;
        }
        self.connection.flush()?;
        Ok(())
    }

    fn pixel_bytes(&self, pixel: u32) -> [u8; 4] {
        match self.connection.setup().image_byte_order {
            ImageOrder::MSB_FIRST => pixel.to_be_bytes(),
            _ => pixel.to_le_bytes(),
        }
    }
}

/// Passwords of WiFi networks have only the characters of ASCII, so nothing else can be typed
pub enum Key {
    Character(char),
    Backspace,
    Enter,
    Escape,
    Other,
}

/// A window that sits in the tray
pub struct Icon {
    pub window: Window,
    gc: Gcontext,
    /// Width and height, as the tray has decided
    pub size: (u16, u16),
    pub see_through: bool,
}
