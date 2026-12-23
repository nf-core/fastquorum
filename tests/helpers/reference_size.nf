include { reference_size } from '../../subworkflows/local/prepare_genome/main'

workflow REFERENCE_SIZE_REGRESSION {
    main:
    def text = '>chr1\n' + 'ACGT' * 3000000 + '\n'
    def plain = file("${params.outdir}/reference.fa")
    plain.parent.mkdirs()
    plain.text = text
    def compressed = file("${params.outdir}/reference.fa.gz")
    new java.util.zip.GZIPOutputStream(compressed.newOutputStream()).withCloseable { stream ->
        stream.write(text.getBytes('US-ASCII'))
    }
    ch_sizes = channel.value([reference_size(plain), reference_size(compressed), text.length(), compressed.size()])

    emit:
    sizes = ch_sizes
}
