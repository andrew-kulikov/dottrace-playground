namespace AllocationLab;

internal sealed class FrameBuffers
{
    private const int BlockSize = 96 * 1024;
    private readonly byte[][] history = new byte[8][];

    public long DecodeFrame(int round)
    {
        long checksum = 0;
        for (int block = 0; block < history.Length; block++)
        {
            var source = new byte[BlockSize];
            Array.Fill(source, (byte)(round + block));
            var copy = new byte[BlockSize];
            Buffer.BlockCopy(source, 0, copy, 0, source.Length);
            foreach (byte value in copy)
                checksum += value;
            history[block] = copy;
        }
        return checksum;
    }
}
