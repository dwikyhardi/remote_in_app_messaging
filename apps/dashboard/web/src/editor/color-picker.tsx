// Asks for a color with a palette and four sliders.
import { useState } from 'react';
import { Button, IconButton, Slider } from '../controls.tsx';
import { Dialog, showDialog } from '../dialogs.tsx';
import { Swatch } from './inputs.tsx';

const PALETTE = ['FFFFFF', 'E0E0E0', '9E9E9E', '424242', '000000', 'D32F2F', 'F57C00', 'FBC02D', '388E3C', '00796B', '1976D2', '303F9F', '7B1FA2', 'C2185B', '5D4037'];
const CHANNELS = [['Red', 1], ['Green', 2], ['Blue', 3], ['Opacity', 0]] as const;
const hex = (parts: readonly number[]) => parts.map((part) => part.toString(16).padStart(2, '0')).join('').toUpperCase();

/**
 * Gives `#RRGGBB`, or `#AARRGGBB` when the color is see-through or `keepAlpha` is set, or undefined when people cancel.
 * `digits` is the color to start from as `AARRGGBB`.
 */
export const pickColor = (title: string, digits: string | null, keepAlpha: boolean) =>
  showDialog<string>((close) => <ColorPicker title={title} start={digits ?? 'FF1976D2'} keepAlpha={keepAlpha} onClose={close} />);

function ColorPicker({ title, start, keepAlpha, onClose }: { title: string; start: string; keepAlpha: boolean; onClose: (color?: string) => void }) {
  // Alpha, red, green, blue, each 0 to 255.
  const [parts, setParts] = useState(() => [0, 2, 4, 6].map((at) => parseInt(start.slice(at, at + 2), 16)));
  const digits = hex(parts);
  const result = `#${digits.startsWith('FF') && !keepAlpha ? digits.slice(2) : digits}`;
  const setPart = (index: number, value: number) => setParts(parts.map((part, i) => (i === index ? value : part)));
  return (
    <Dialog title={title} onClose={() => onClose()} actions={<><Button kind="text" onClick={() => onClose()}>Cancel</Button><Button kind="primary" onClick={() => onClose(result)}>Use this color</Button></>}>
      <div className="row"><Swatch digits={digits} big /><span>{result}</span></div>
      <div className="row editor-palette">
        {PALETTE.map((color, i) => (
          // Keeps how see-through the color is.
          <IconButton key={color} icon={<Swatch digits={`FF${color}`} />} label={`#${color}`} {...(i === 0 && { 'data-first': true })} onClick={() => setParts([parts[0]!, ...[0, 2, 4].map((at) => parseInt(color.slice(at, at + 2), 16))])} />
        ))}
      </div>
      {CHANNELS.map(([name, index]) => <Slider key={name} label={name} min={0} max={255} value={parts[index]} onChange={(e) => setPart(index, Number(e.target.value))} />)}
    </Dialog>
  );
}
