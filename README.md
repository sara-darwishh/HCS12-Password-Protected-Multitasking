# HCS12 Password-Protected Multitasking

An assembly program for the Freescale MC9S12DT256 microcontroller. It asks for a password, then uses **timer interrupts** to switch between tasks that control LEDs, a potentiometer, a light sensor and an LCD.

![Task schedule over time](images/task-schedule.png)

**Course:** COE 324 laboratory, Lebanese American University<br>
**Team:** Ali Zein, Sara Darwish, Fatima Mrad

## What it does

1. The LCD shows **Enter Password**, and the user sets a 4-bit password on the DIP switches.
2. When the password is correct, an LED turns on and the LCD shows **CORRECT**.
3. A 500 ms timer interrupt then switches between two phases:

| Phase | Time | What happens |
|---|---|---|
| Task 1 | 10 s | LEDs shift to the right. The potentiometer sets the speed, from 40 to 320 ms per step |
| Tasks 2 and 3 | 20 s | The light sensor turns on an LED in the dark, and its value is shown in hexadecimal on the LCD |

4. Pressing **PB1** at any time starts Task 4: *Program has Ended* scrolls across the LCD, then the LCD and all LEDs turn off.

## Program flow

![Program flowchart](images/program-flowchart.png)

## Hardware

- **Board:** Axiom CSMB12D with the MC9S12DT256
- **Tool:** CodeWarrior

| Device | Connection | Use |
|---|---|---|
| 8 × 2 LCD | SPI0, through a 74HC595 shift register | Messages and sensor value |
| DIP switches | PB3 to PB0 | Password |
| On-board LEDs | PB7 to PB4 | Shifting LEDs |
| Potentiometer | AN05 | LED speed |
| Light sensor | AN04 | Darkness detection |
| Push button PB1 | IRQ pin | Ends the program |
| Two breadboard LEDs | PA0, PA1 | Correct password, darkness |

## Design choices

- **Short interrupts:** the interrupt routines only change flags. The main program does the work, so an LCD message is never cut in the middle.
- **One timer, two uses:** the same timer gives the 500 ms interrupt and later the 200 ms scroll delay.
- **One converter, two sensors:** the program changes the analog channel when it changes phase.
- **Button bounce:** the button interrupt turns itself off after the first press.

## Problems we solved

| Problem | Solution |
|---|---|
| Scrolling was too slow, because each LCD byte waited 80 ms | A shorter LCD delay is used only while scrolling |
| A 200 ms delay was needed while interrupts were off | The program checks the timer flag directly |
| LEDs and switches are active-low | The switch value is inverted, and the LED pattern is rotated with ones |

## Run it

1. In CodeWarrior, create an **absolute assembly** project for the MC9S12DT256.
2. Replace the project's `main.asm` with [`src/main.asm`](src/main.asm).
3. Build it, download it to the board and run it.
4. Set the password on the DIP switches. The default is `10` (binary `1010`), stored at `PWD_Q3`.

The program assumes a 2 MHz bus clock.
