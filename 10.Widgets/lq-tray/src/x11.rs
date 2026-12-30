//! Everything that talks to the X server: putting icons into the tray, and pictures into windows.
//!
//! The tray is a window of another program: Qubes' GUI agent in a qube, the panel in dom0. The
//! rules between it and us are the "System Tray Protocol" and "XEmbed" of freedesktop.org.

use crate::draw::Canvas;
use std::error::Error;
use x11rb::connection::Connection;
use x11rb::properties::{WmSizeHints, WmSizeHintsSpecification};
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
        _NET_WM_WINDOW_TYPE_DIALOG,
        WM_DELETE_WINDOW,
        WM_PROTOCOLS,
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
        let events = EventMask::EXPOSURE | EventMask::STRUCTURE_NOTIFY | EventMask::BUTTON_PRESS;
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

    /// How much larger than usual to draw: 2 on a screen with very small pixels
    pub fn scale(&self) -> usize {
        (self.screen.height_in_pixels as usize / 1300 + 1).min(3)
    }

    /// Open an ordinary window of this size near a point of the screen, where an icon was clicked.
    /// It has the frame that Qubes puts around windows, so one can see which qube it belongs to.
    pub fn open_window(&self, title: &str, near: (i16, i16), size: (u16, u16)) -> Result<Window> {
        let c = &self.connection;
        let (width, height) = (self.screen.width_in_pixels as i32, self.screen.height_in_pixels as i32);
        let left = (near.0 as i32 - size.0 as i32 / 2).min(width - size.0 as i32 - 8).max(8);
        // below a panel at the top of the screen, above one at the bottom
        let gap = 32 * self.scale() as i32;
        let top = if (near.1 as i32) < height / 2 { near.1 as i32 + gap } else { near.1 as i32 - size.1 as i32 - gap };
        let events = EventMask::EXPOSURE | EventMask::BUTTON_PRESS | EventMask::BUTTON_RELEASE | EventMask::POINTER_MOTION
            | EventMask::LEAVE_WINDOW | EventMask::KEY_PRESS;
        let attributes = CreateWindowAux::new().event_mask(events);
        let (window, copy) = (c.generate_id()?, COPY_FROM_PARENT);
        let (x, y) = (left as i16, top.max(8) as i16);
        c.create_window(24, window, self.screen.root, x, y, size.0, size.1, 0, WindowClass::INPUT_OUTPUT, copy, &attributes)?;
        self.set_title(window, title)?;
        c.change_property8(PropMode::REPLACE, window, AtomEnum::WM_NAME, AtomEnum::STRING, title.as_bytes())?;
        c.change_property8(PropMode::REPLACE, window, AtomEnum::WM_CLASS, AtomEnum::STRING, b"lq-tray\0lq-tray\0")?;
        let a = &self.atoms;
        c.change_property32(PropMode::REPLACE, window, a._NET_WM_WINDOW_TYPE, AtomEnum::ATOM, &[a._NET_WM_WINDOW_TYPE_DIALOG])?;
        c.change_property32(PropMode::REPLACE, window, a.WM_PROTOCOLS, AtomEnum::ATOM, &[a.WM_DELETE_WINDOW])?;
        self.fix_size(window, size)?;
        c.map_window(window)?;
        c.flush()?;
        Ok(window)
    }

    pub fn resize(&self, window: Window, size: (u16, u16)) -> Result<()> {
        self.fix_size(window, size)?;
        self.connection.configure_window(window, &ConfigureWindowAux::new().width(size.0 as u32).height(size.1 as u32))?;
        Ok(())
    }

    /// Tell the window manager that only we change the size, and that we have chosen the position
    fn fix_size(&self, window: Window, size: (u16, u16)) -> Result<()> {
        let size = Some((size.0 as i32, size.1 as i32));
        let hints = WmSizeHints { position: Some((WmSizeHintsSpecification::UserSpecified, 0, 0)), min_size: size, max_size: size, ..Default::default() };
        hints.set_normal_hints(&self.connection, window)?;
        Ok(())
    }

    pub fn paint(&self, window: Window, canvas: &Canvas) -> Result<()> {
        self.put(window, self.gc, 24, canvas)
    }

    pub fn close(&self, window: Window) -> Result<()> {
        self.connection.destroy_window(window)?;
        self.connection.flush()?;
        Ok(())
    }

    /// Does this message say that the user closes a window?
    pub fn is_close(&self, message: &ClientMessageEvent) -> bool {
        message.type_ == self.atoms.WM_PROTOCOLS && message.data.as_data32()[0] == self.atoms.WM_DELETE_WINDOW
    }

    pub fn is_escape(&self, key: &KeyPressEvent) -> Result<bool> {
        const ESCAPE: Keysym = 0xff1b;
        Ok(self.connection.get_keyboard_mapping(key.detail, 1)?.reply()?.keysyms.first() == Some(&ESCAPE))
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

/// A window that sits in the tray
pub struct Icon {
    pub window: Window,
    gc: Gcontext,
    /// Width and height, as the tray has decided
    pub size: (u16, u16),
    pub see_through: bool,
}
